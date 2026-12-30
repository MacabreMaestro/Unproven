class_name NationBook
extends RefCounted
## What there is to tell about the nations of a world: full names, descriptions, histories and
## flags. The four main nations are written by hand. The neutral ones follow from what the map
## holds (land, coast, towns, industry, neighbors) and from the seed, so they are the same on every
## computer and nothing of it has to be saved. Takes a moment: for a worker.
##
## make() gives one Dictionary for each nation, in the order of their numbers:
##   id, great (index in MAIN, -1 = neutral nation), color, name ("Rinar"), title ("Republic of Rinar")
##   short      one line for its card
##   text       the whole description, with its history
##   status     "At war with Vostrel", "Neutral" ...
##   land       km²
##   facts      [[label, value]] of its land here
##   flag       see NationFlag
##   suggested  the nation the world's difficulty suggests

## By their number in the generator (politics.h, kGreatPowers).
const MAIN: Array[Dictionary] = [
	{"title": "Hallstrand Federation", "short": "Engineers and industry",
		"flag": {"pattern": "hoist", "colors": [Color("2f4d7a"), Color("c9d2dc"), Color("2f4d7a")], "emblem": "gear", "ink": Color("c9d2dc")},
		"text": "A federation of industrial provinces, led by a directorate of engineers. Hallstrand respects competence, precision and procedure, and would rather build one good machine than three poor ones.\n\nIts factories are the best anywhere, but they run on ore and fuel from abroad. That dependence is behind most of its quarrels.",
		"history": "Its provinces joined over a shared railway: first the timetable, then the tariffs, then the government. The directorate that ran the line never gave the power back. It argues to this day whether the federation should grow by trade or by force.",
		"known_for": "Precision machinery, engines, combined arms"},
	{"title": "Meridian Commonwealth", "short": "Size, supply and mass production",
		"flag": {"pattern": "bands", "colors": [Color("35683f"), Color("e4dcc2"), Color("35683f")], "emblem": "compass", "ink": Color("a8782a")},
		"text": "An elected union of states with a great deal of farmland, and even more factories. Meridian is slow to enter a war and hard to stop once it has: what it builds, it builds by the thousand.\n\nPublic opinion decides here. Governments that start wars lightly, or lose them slowly, do not last.",
		"history": "The states signed their union after a long drought, to share grain and pay for harbors together. Since then every generation has argued about the same thing: whether the rest of the world is any of their business. Volunteers usually leave before the vote is counted.",
		"known_for": "Logistics, air and sea power, trucks"},
	{"title": "Vostrel Union", "short": "Endurance and numbers",
		"flag": {"pattern": "halves", "colors": [Color("8f3a32"), Color("2b2a2e"), Color("8f3a32")], "emblem": "mountain", "ink": Color("d9cfbd")},
		"text": "A union governed by a council and its powerful chairman. Vostrel expects to be attacked and prepares for it: deep defenses, great stocks, and machines that anyone can repair with a hammer.\n\nIt gives ground, waits, and comes back with everything at once.",
		"history": "It has been invaded more often than any other nation, and every town keeps a monument to one siege or another. The council was formed during the last of them and promised to step down after the war. The state of emergency has been extended every year since.",
		"known_for": "Artillery, armor in great numbers, raw materials"},
	{"title": "Aokai Isles", "short": "Seafarers and shipbuilders",
		"flag": {"pattern": "border", "colors": [Color("1f4450"), Color("c9973a"), Color("1f4450")], "emblem": "waves", "ink": Color("e6dcc0")},
		"text": "A council of seafaring houses under a ceremonial sovereign. Aokai values discipline and continuity, plans for years, and then acts within a day.\n\nIt kept the name of the islands it came from. It has little of its own to mine or drill, so its shipping lanes are its lifeline, and its weak spot.",
		"history": "The houses fought one another for two centuries before they agreed to share a fleet. Each still builds its own ships and watches how the others build theirs. An old dispute over a strait has never been settled, only postponed.",
		"known_for": "Fleets, long-range aircraft, electronics"},
]

const GOVERNMENTS := [   # [title, what it is called, who rules, from this share of the largest neutral nation's land]
	["Republic of %s", "republic", "an elected assembly", 0.0],
	["Kingdom of %s", "kingdom", "an old royal house and its ministers", 0.35],
	["Duchy of %s", "duchy", "a duke and a small council", 0.0],
	["Free State of %s", "free state", "a council of its towns", 0.0],
	["Confederation of %s", "confederation", "delegates from its districts", 0.5],
	["Principality of %s", "principality", "a princely family and a parliament", 0.0],
	["Regency of %s", "regency", "a regent, until the succession is settled", 0.2],
	["Assembly of %s", "assembly state", "guilds and unions that vote together", 0.25],
]
const FOUNDED := [
	"%s was founded %d years ago by settlers from three rival towns, who agreed on little except a name.",
	"%s began %d years ago as a toll station, and grew because nobody could go around it.",
	"%s became independent %d years ago, when a distant government stopped answering its letters.",
	"%s is %d years old. It was drawn on a map to keep two larger neighbors apart, and has taken the job seriously ever since.",
	"%s was united %d years ago by a marriage, a debt and a very short war.",
	"%s broke away %d years ago in a revolt that started over the price of salt.",
]
const TROUBLES := [
	"A great fire destroyed much of %s some generations ago. The city was rebuilt in stone, with wide streets, and is proud of both.",
	"A flood once cut %s off for a whole winter. Every house there still keeps a boat.",
	"Two failed harvests in a row nearly ended the state. Since then the granaries of %s have never been less than half full.",
	"A bank in %s once collapsed and took the government with it. Budgets have been read aloud in public ever since.",
	"The mint of %s was robbed in broad daylight, and the culprits were never found. Everyone in the city claims to know who did it.",
	"An epidemic emptied %s for two years. Its hospital has been the best funded building in the country since.",
]
const NEIGHBORS := [
	"Its border with %s has been moved four times in a century, never by more than a village.",
	"It fought %s once over a river crossing. Both sides still celebrate it as a victory.",
	"Half of what it sells goes to %s, which makes for polite and careful diplomacy.",
	"It and %s have not agreed on the course of their border, and have agreed not to mention it.",
]
const ALONE := [
	"It shares no border on land, and treats every ship on the horizon as either a customer or a problem.",
	"With no neighbors on land, it has never needed much of an army. Some of its officers would like that to change.",
]
const WAR_VIEWS := [
	"It declared itself neutral on the first day of the war between %s, and has turned away envoys from both sides.",
	"The war between %s has made it nervous and rather rich. It sells to both sides and trusts neither.",
	"It stays out of the war between %s, but volunteers leave quietly every week, in both directions.",
]
const PEACE_VIEWS := [
	"It belongs to no alliance, and hosts the conferences of those who do.",
	"It watches the main nations closely and keeps its reserves called up a little longer each year.",
	"Its ministers say that it has no enemies. Its generals say that it has no plans for any.",
]
## [site kinds, what it is called in a line, what it lives from]
const TRADES := [
	[["Shipyard"], "Shipbuilding", "its shipyards"],
	[["Dock"], "Seafaring", "its harbors and shipping"],
	[["Steelworks"], "Steelmaking", "its steelworks"],
	[["Refinery"], "Oil-rich", "its refineries"],
	[["Factory"], "Manufacturing", "its factories"],
	[["Research"], "Scholarly", "its laboratories and schools"],
]
const LANDS := {"Grassland": "farmland", "Desert": "desert", "Arctic": "the far cold", "Rainforest": "rainforest"}

const PATTERNS := ["bands", "pales", "halves", "hoist", "chevron", "bend", "border", "field"]
const DARKS: Array[Color] = [Color("27405f"), Color("6b2737"), Color("2f5a46"), Color("4a3560"), Color("7a4a22"), Color("23505a"), Color("3c3f46"), Color("5a5a2a")]
const LIGHTS: Array[Color] = [Color("e6dfcb"), Color("d8b45a"), Color("b9cbd6"), Color("d99a6c"), Color("c4d0a4")]
const EMBLEMS := ["star", "compass", "gear", "mountain", "tree", "tower", "waves", "anchor", "diamond", "ring"]


static func make(map: UnpWorldMap) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var politics := map.get_politics()
	var nations: Array = politics.nations
	if nations.is_empty():
		return out
	var borders := map.get_nation_borders()
	var names := {}
	var capitals := {}
	var towns := {}
	var trades := {}   # nation -> {site kind -> how many}
	var most := 1.0
	for nation: Dictionary in nations:
		names[int(nation.id)] = str(nation.name)
		trades[int(nation.id)] = {}
		if int(nation.great) < 0:
			most = maxf(most, float(nation.area_km2))
	for town: Dictionary in map.get_settlements():
		if town.kind == "Capital":
			capitals[int(town.nation)] = str(town.name)
		if town.kind != "Village":
			towns[int(town.nation)] = int(towns.get(int(town.nation), 0)) + 1
	for site: Dictionary in map.get_sites():
		var of: Dictionary = trades.get(int(site.nation), {})
		of[site.kind] = int(of.get(site.kind, 0)) + 1
	var flags := {}
	for nation: Dictionary in nations:
		var id := int(nation.id)
		var beside: PackedStringArray = []
		for other: int in borders[id]:
			beside.append(names[other])
		var entry := {"id": id, "great": int(nation.great), "color": nation.color, "name": nation.name, "status": _status(nation, nations),
			"suggested": id == int(politics.player), "land": float(nation.area_km2),
			"facts": [
				["Capital", capitals.get(id, "None")],
				["Land", "%s km²" % WorldConfig.group_digits(roundi(float(nation.area_km2)))],
				["Population", WorldConfig.group_digits(roundi(float(nation.population) / 1000.0) * 1000)],
				["Towns", str(int(towns.get(id, 0)))],
				["Coast", "Yes" if nation.coastal else "None"],
				["Borders", ", ".join(beside) if not beside.is_empty() else "None on land"],
			]}
		if int(nation.great) >= 0:
			var about: Dictionary = MAIN[int(nation.great)]
			entry.merge({"title": about.title, "short": about.short, "flag": about.flag, "text": "%s\n\n%s" % [about.text, about.history]})
			entry.facts.append(["Known for", about.known_for])
		else:
			var rng := RandomNumberGenerator.new()
			rng.seed = hash("%d %d %s" % [map.get_seed(), id, nation.name])
			_invent(entry, rng, nation, float(nation.area_km2) / most, trades[id], map.get_biome_name(nation.capital),
				beside, _at_war(nations), str(capitals.get(id, nation.name)))
			entry["flag"] = _new_flag(rng, flags)
		out.append(entry)
	return out


## "At war with Vostrel. Allied with Meridian."
static func _status(nation: Dictionary, nations: Array) -> String:
	if int(nation.side) == 0:
		return "Neutral"
	var against: PackedStringArray = []
	var beside: PackedStringArray = []
	for other: Dictionary in nations:
		if int(other.id) != int(nation.id) and int(other.side) != 0:
			(beside if int(other.side) == int(nation.side) else against).append(other.name)
	var out := "At war with %s" % " and ".join(against)
	return out if beside.is_empty() else "%s, allied with %s" % [out, " and ".join(beside)]


## "Meridian and Vostrel", or "Aokai and Hallstrand on one side, Meridian and Vostrel on the other"; "" in peace.
static func _at_war(nations: Array) -> String:
	var sides: Array[PackedStringArray] = [[], []]
	for nation: Dictionary in nations:
		if int(nation.side) > 0:
			sides[int(nation.side) - 1].append(nation.name)
	if sides[0].is_empty() or sides[1].is_empty():
		return ""
	if sides[0].size() == 1 and sides[1].size() == 1:
		return "%s and %s" % [sides[0][0], sides[1][0]]
	return "%s on one side and %s on the other" % [" and ".join(sides[0]), " and ".join(sides[1])]


static func _pick(rng: RandomNumberGenerator, from: Array) -> Variant:
	return from[rng.randi() % from.size()]


static func _invent(entry: Dictionary, rng: RandomNumberGenerator, nation: Dictionary, size: float, sites: Dictionary, biome: String,
		beside: PackedStringArray, war: String, capital: String) -> void:
	var government: Array = _pick(rng, GOVERNMENTS.filter(func(kind: Array) -> bool: return size >= float(kind[3])))
	var trade := ["Farming", "its farms and markets"]
	var best := 0.0
	for kind: Array in TRADES:   # rarer ones say more about it
		var count := 0.0
		for site: String in kind[0]:
			count += float(sites.get(site, 0)) * {"Shipyard": 3.0, "Research": 2.5, "Refinery": 2.0, "Steelworks": 2.0}.get(site, 1.0)
		if count > best:
			best = count
			trade = [kind[1], kind[2]]
	var land: String = LANDS.get(biome, "farmland")
	var where := ("on the coast" if nation.coastal else "without a coast")
	entry["title"] = str(government[0]) % nation.name
	entry["short"] = "%s %s" % [trade[0], government[1]]
	var text := "%s neutral nation %s, governed by %s. It lives from %s; around the capital, %s, lies %s." % [
		"A large" if size > 0.7 else "A" if size > 0.3 else "A small", where, government[2], trade[1], capital, land]
	text += "\n\n" + str(_pick(rng, FOUNDED)) % [nation.name, rng.randi_range(4, 46) * 10 + rng.randi_range(1, 9)]
	text += " " + str(_pick(rng, TROUBLES)) % capital
	text += "\n\n" + (str(_pick(rng, ALONE)) if beside.is_empty() else str(_pick(rng, NEIGHBORS)) % beside[rng.randi() % beside.size()])
	text += " " + (str(_pick(rng, PEACE_VIEWS)) if war.is_empty() else str(_pick(rng, WAR_VIEWS)) % war)
	entry["text"] = text


## Always with an emblem: plain stripes would soon be the flag of a real country.
static func _new_flag(rng: RandomNumberGenerator, taken: Dictionary) -> Dictionary:
	var out := {}
	for attempt in 12:
		var dark: Color = _pick(rng, DARKS)
		var light: Color = _pick(rng, LIGHTS)
		var other: Color = _pick(rng, DARKS)
		while other == dark:
			other = _pick(rng, DARKS)
		var pattern: String = _pick(rng, PATTERNS)
		var emblem: String = _pick(rng, EMBLEMS)
		out = {"pattern": pattern, "colors": [dark, light, other], "emblem": emblem,
			"ink": dark if pattern in ["bands", "pales"] else light}   # these have it on the light middle
		var key := "%s %s" % [pattern, dark]
		if not taken.has(key) and not taken.has(emblem) or attempt == 11:
			taken[key] = true
			taken[emblem] = true
			if taken.size() > 2 * EMBLEMS.size() - 2:   # all emblems used: they may come again
				taken.clear()
			break
	return out
