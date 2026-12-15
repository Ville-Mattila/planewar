class_name BootRoute extends RefCounted
## Where boot hands off (06 s8 flowchart Boot -> Gate -> First -> Age / Menu). Pure: the boot flow feeds the facts.
## First run goes Age and language -> Campaign M1 when a mission file exists (02 s16.3 `mNN_<id>.json`), else the menu.

const CAMPAIGN_DIR: String = "res://content/campaign"
const MISSION_ONE_PREFIX: String = "m01_"
const MISSION_EXT: String = ".json"


## First screen after the boot screen: the web start gate, the age prompt on a first run, else the menu.
static func after_boot(web: bool, user_activated: bool, first_run: bool) -> StringName:
	if web and not user_activated:
		return ScreenId.START_GATE
	return ScreenId.AGE_GATE if first_run else ScreenId.MAIN_MENU


## After the start gate (the tap unlocked audio): the age prompt on a first run, else the menu.
static func after_start_gate(first_run: bool) -> StringName:
	return ScreenId.AGE_GATE if first_run else ScreenId.MAIN_MENU


## After the age prompt: Loading for Mission 1 when present (args from `mission_args`), else the menu.
static func after_age(mission_id: StringName) -> StringName:
	return ScreenId.LOADING if mission_id != &"" else ScreenId.MAIN_MENU


## Stem of the first mission file ("m01_<id>") under `dir`, or &"" while none is authored.
static func mission_one(dir: String = CAMPAIGN_DIR) -> StringName:
	var best: String = ""
	for f: String in DirAccess.get_files_at(dir):
		if f.begins_with(MISSION_ONE_PREFIX) and f.ends_with(MISSION_EXT) and (best.is_empty() or f < best):
			best = f
	return StringName(best.trim_suffix(MISSION_EXT))


static func mission_args(mission_id: StringName) -> Dictionary:
	return {"mission": String(mission_id), "mode": "campaign", "first_run": true}
