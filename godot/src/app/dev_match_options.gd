class_name DevMatchOptions extends RefCounted
## UX-66: the command line of the dev match entry (`godot --path godot res://scenes/app/dev_match.tscn -- --map=cradle
## --bots=3 --difficulty=normal --seed=7`). Flags: `--map`, `--bots` (0..7, slots spread over the map's start slots),
## `--difficulty` (bot_profiles tier id), `--seed`, `--hud=0` (clean footage: HudRoot hidden), `--warp=<ticks>` (sim ticks
## run before the first frame), `--possess=dart|crawler` (possess the first own one as soon as it exists), `--alt=<m>`
## (orbit altitude), `--sun=<s>` (moving sun), `--stage=1` (screenshot staging), `--reduced=1` (06 s10 reduced motion: view effects and camera), `--frames=<n>` / `--seconds=<s>` (print the frame p50 / p95 and quit), `--focus=<deg>` (camera away from the Core), `--pip2d=1` (2D PiP), `--shot=<png>` (saved at the end).

const BOT_SLOTS: Array[int] = [4, 2, 6, 1, 5, 3, 7]   ## spread around the cradle ring, opposite of slot 0 first
const LOCAL_SLOT: int = 0
const DOCTRINE: StringName = &"vanguard"

var map_id: StringName = &"cradle"
var bots: int = 1
var difficulty: StringName = &"normal"
var seed_value: int = 1
var hud: bool = true
var reduced: bool = false
var sun_period_s: float = 0.0   ## `--sun=<s>`: a moving sun, one turn per <s> seconds
var stage: bool = false   ## `--stage=1`: stage a damaged Dart, an alert and a ghost for a screenshot
var warp_ticks: int = 0
var possess: StringName = &""
var altitude_m: float = OrbitController.HOME_ALTITUDE
var frames: int = 0
var seconds: float = 0.0
var shot_path: String = ""
var focus_deg: float = 0.0   ## `--focus=<deg>`: the orbit camera starts this many degrees of longitude away from the Core (PiP screenshots)
var pip_2d: bool = false   ## `--pip2d=1`: the 2D schematic PiP (the `pip_2d` setting, UX-15)


static func parse(args: PackedStringArray) -> DevMatchOptions:
	var o: DevMatchOptions = DevMatchOptions.new()
	for a: String in args:
		var kv: PackedStringArray = a.trim_prefix("--").split("=", true, 1)
		var v: String = kv[1] if kv.size() > 1 else ""
		match kv[0]:
			"map":
				o.map_id = StringName(v)
			"bots":
				o.bots = clampi(int(v), 0, BOT_SLOTS.size())
			"difficulty":
				o.difficulty = StringName(v)
			"seed":
				o.seed_value = int(v)
			"hud":
				o.hud = v != "0"
			"sun":
				o.sun_period_s = maxf(0.0, float(v))
			"stage":
				o.stage = v != "0"
			"reduced":
				o.reduced = v != "0"
			"warp":
				o.warp_ticks = maxi(0, int(v))
			"possess":
				o.possess = StringName(v)
			"alt":
				o.altitude_m = maxf(1.0, float(v))
			"frames":
				o.frames = maxi(0, int(v))
			"seconds":
				o.seconds = maxf(0.0, float(v))
			"focus":
				o.focus_deg = float(v)
			"pip2d":
				o.pip_2d = v != "0"
			"shot":
				o.shot_path = v
	return o


## Local human on slot 0 (team 0), every bot on team 1.
func to_setup() -> MatchSetup:
	var s: MatchSetup = MatchSetup.new()
	s.map_id = map_id
	s.seed_value = seed_value
	s.sun_period_s = sun_period_s
	s.local_slot = LOCAL_SLOT
	var _h: MatchSetup = s.add(MatchSlot.make(LOCAL_SLOT, 0, DOCTRINE, PlayerTable.KIND_HUMAN))
	for i: int in bots:
		var _b: MatchSetup = s.add(MatchSlot.make(BOT_SLOTS[i], 1, DOCTRINE, PlayerTable.KIND_BOT, difficulty))
	return s
