class_name InterestFeed extends Node
## UX-42 (R0 A-212, 04 s4.1, s4.4): tells the server where this client's camera looks, for every online client (player or
## spectator): the camera tier, the interest cell of its focus and its altitude. `ClientSession.set_interest_hint` sends
## only changes, at most 5 per second, and again after a reconnect.

var match_host: MatchHost = null


func _init(p_host: MatchHost) -> void:
	match_host = p_host
	name = "InterestFeed"


func _process(_delta: float) -> void:
	var online: OnlineMatchController = match_host.controller as OnlineMatchController
	var rig: CameraRig = match_host.rig
	if online == null or online.client == null or rig == null:
		return
	var chase: bool = rig.tier == CameraRig.Tier.CHASE
	var eye: Vector3 = rig.xform.origin
	var focus: Vector3 = eye if chase else match_host.orbit.controller.d_f
	var altitude: float = eye.length() - Sphere.PLANET_RADIUS if chase else match_host.orbit.controller.altitude()
	var h: PackedInt32Array = hint(rig.tier, focus, altitude)
	if not h.is_empty():
		online.client.set_interest_hint(h[0], h[1], h[2], h[3])


## [camera_tier, focus_cell, altitude_m, radius_m] of a camera looking at `focus` from `altitude`, empty without a
## focus. `CameraRig.Tier` and the wire's CameraTier share their order; the radius is the altitude (the server reads
## tier and cell).
static func hint(tier: int, focus: Vector3, altitude: float) -> PackedInt32Array:
	if focus.length_squared() <= 0.0:
		return PackedInt32Array()
	var alt: int = clampi(floori(altitude), 0, SessionCodec.HINT_ALTITUDE_MAX)
	return PackedInt32Array([tier, Sphere.cell_of(focus.normalized(), Sphere.GRID_INTEREST), alt, alt])
