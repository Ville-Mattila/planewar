class_name CommandFocus extends RefCounted
## APP-05: who has the input now. Exactly one owner gets Esc, Android back, pad B and the stick: the pause menu, flying, an
## overlay (Roster, re-embodiment chooser), placement, the order menu, the focused drawer, or plain command (RTS).

enum Holder { PAUSE, FLIGHT, OVERLAY, PLACEMENT, MENU, DRAWER, RTS, SPECTATE }

## All a player who only watches still does here: looking and selecting. The rest, keys and pad, is the spectator overlay's.
const WATCHING: Array[StringName] = [Intents.SELECT, Intents.SELECT_BOX, Intents.SELECT_PAINT, Intents.SELECT_SAME,
		Intents.DESELECT, Intents.ORDER, Intents.CAM_PAN_GRAB, Intents.CAM_PAN_VEL, Intents.BACK]

var cmd: MatchCommandHost = null

var _set_menu: bool = false          ## this put the router in MENU for an overlay


func holder() -> Holder:
	if cmd.controller.is_paused():
		return Holder.PAUSE
	if overlay_open():
		return Holder.OVERLAY
	if cmd.spectating():
		return Holder.SPECTATE
	if cmd.controller.possessed_id != 0:
		return Holder.FLIGHT
	if cmd.build.is_placing():
		return Holder.PLACEMENT
	if cmd.radial.is_open:
		return Holder.MENU
	return Holder.DRAWER if cmd.build.has_focus() else Holder.RTS


## The Roster or the chooser is up (a pad's B must come to `close_top` then, not to the match).
func overlay_open() -> bool:
	return cmd.host.ui_host.roster_panel.is_open or cmd.host.ui_host.chooser_view.chooser.open


## One step back inside what the holder owns; false when there is nothing (then Back means pause).
func close_top() -> bool:
	match holder():
		Holder.OVERLAY:
			if cmd.host.ui_host.roster_panel.is_open:
				cmd.host.ui_host.roster_panel.close()
			else:
				var _c: bool = cmd.host.ui_host.chooser_view.chooser.choose(1)
			return true
		Holder.PLACEMENT:
			cmd.build.cancel()
			return true
		Holder.MENU:
			cmd.radial.close()
			return true
		Holder.DRAWER:
			return cmd.build.back()
		Holder.SPECTATE:
			if _close_watch_list():
				return true
			if cmd.selection.size() > 0:
				cmd.selection.clear()
				return true
		Holder.RTS:
			if cmd.build.back():
				return true
			if cmd.selection.size() > 0:
				cmd.selection.clear()
				return true
	return false


## UX-42: the spectator's player list closes first. Read by name: false where there is no spectator host.
func _close_watch_list() -> bool:
	var found: Variant = cmd.host.get(&"spectator")
	if not (found is Object):
		return false
	var watcher: Object = found
	return watcher.has_method(&"close_list") and watcher.call(&"close_list") == true


## DESELECT (Esc / B with a selection): an open order menu closes alone.
func deselect() -> void:
	if cmd.radial.is_open:
		cmd.radial.close()
	else:
		cmd.selection.clear()
		cmd.follow = false


## The overlays take the keys and the pad: the router goes to MENU while one is up. Called every frame.
func sync_menu() -> void:
	if cmd.controller.is_paused():
		return
	var up: bool = overlay_open()
	var router: InputRouter = cmd.controller.router
	if up and cmd.commanding():
		router.set_mode(InputRouter.Mode.MENU)
		_set_menu = true
	elif not up and _set_menu:
		_set_menu = false
		if router.current_mode() == InputRouter.Mode.MENU:
			router.set_mode(InputRouter.Mode.RTS)   # only ever set from RTS
