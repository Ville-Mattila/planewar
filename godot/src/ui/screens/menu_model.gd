class_name MenuModel extends RefCounted
## Main menu states and item rules (06 s8 table: GUEST, SIGNED_IN, OFFLINE, CONTINUE_AVAILABLE, UPDATE_REQUIRED).
## Pure: the screen asks for the state, the item order and the enabled flags. Item ids are the s8 edges from Menu.

enum State { GUEST, SIGNED_IN, OFFLINE, CONTINUE_AVAILABLE, UPDATE_REQUIRED }

const ONLINE: StringName = &"online"
const SKIRMISH: StringName = &"skirmish"
const COOP: StringName = &"coop"
const CAMPAIGN: StringName = &"campaign"
const REPLAYS: StringName = &"replays"
const SETTINGS: StringName = &"settings"
const PROFILE: StringName = &"profile"
const CONTINUE: StringName = &"continue"
const LOAD: StringName = &"load"
const ABOUT: StringName = &"about"
const QUIT: StringName = &"quit"


## Priority: an update blocks everything online, then offline, then a saved match, then the account state.
static func state_for(signed_in: bool, reachable: bool, continue_available: bool, update_required: bool) -> State:
	if update_required:
		return State.UPDATE_REQUIRED
	if not reachable:
		return State.OFFLINE
	if continue_available:
		return State.CONTINUE_AVAILABLE
	return State.SIGNED_IN if signed_in else State.GUEST


## Item ids in menu order. Continue leads when a saved match can be loaded, then Load game (UX-42) when a slot holds
## anything, loadable or not; Quit is native only (06 s8 Navigation).
static func items(continue_available: bool, native: bool, saves_available: bool = false) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	if continue_available:
		var _c: bool = out.append(String(CONTINUE))
	if saves_available:
		var _l: bool = out.append(String(LOAD))
	for id: StringName in [ONLINE, SKIRMISH, COOP, CAMPAIGN, REPLAYS, SETTINGS, PROFILE, ABOUT]:
		var _i: bool = out.append(String(id))
	if native:
		var _q: bool = out.append(String(QUIT))
	return out


## Play online is unavailable offline and while an update is required; every other item stays enabled.
static func enabled(id: StringName, state: State) -> bool:
	if id == ONLINE:
		return state != State.OFFLINE and state != State.UPDATE_REQUIRED
	return true


## Locale key of the status line under the title.
static func status_key(state: State) -> StringName:
	match state:
		State.GUEST:
			return &"ui.menu.status.guest"
		State.SIGNED_IN:
			return &"ui.menu.status.signed_in"
		State.OFFLINE:
			return &"ui.menu.status.offline"
		State.CONTINUE_AVAILABLE:
			return &"ui.menu.status.continue"
		State.UPDATE_REQUIRED:
			return &"ui.menu.status.update_required"
	return &"ui.menu.status.guest"


## Footer values (ADR-12): version, content hash and git SHA, shown as given; empty values read as "-".
static func footer_params(version: String, content_hash: String, git_sha: String) -> Dictionary:
	return {
		"version": version if not version.is_empty() else "-",
		"hash": content_hash if not content_hash.is_empty() else "-",
		"sha": git_sha if not git_sha.is_empty() else "-",
	}
