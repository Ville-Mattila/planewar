class_name MatchSaves extends RefCounted
## APP-04: where the offline save lives. One quick save (the pause menu's Save; the main menu's Continue and the pause
## menu's Load read it). UX-42 adds the manual slots and the autosave beside it.

const DIR: String = "user://saves"
const QUICK: String = "user://saves/quick.pws"


static func has(path: String = QUICK) -> bool:
	return FileAccess.file_exists(path)


## Writes `controller`'s match; an online one is refused by its own `save_file`.
static func write(controller: MatchController, path: String = QUICK) -> Error:
	var dir: Result = Saves.try_make_dir(path.get_base_dir())
	return controller.save_file(path) if dir.ok else ERR_CANT_CREATE
