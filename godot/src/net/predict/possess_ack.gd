class_name PossessAck extends RefCounted
## One POSSESS_ACK (0x89, channel 3, 04 s2.3 / s5.4) as values: the possessed entity, the possession epoch the client's
## INPUT must carry, the server tick the state belongs to (the end of that tick) and the state Prediction seeds its
## ring from. Floats are the wire's f32; `rot` is the ship basis (x right, y up, z = -forward) as a unit quaternion.

var entity: int = 0                         ## EntityId (u32)
var epoch: int = 0                          ## u16, +1 per possession of the slot (04 s5.2)
var tick: int = 0                           ## u32
var p: Vector3 = Vector3.ZERO
var v: Vector3 = Vector3.ZERO
var rot: Quaternion = Quaternion.IDENTITY
var fuel_s: int = 0                         ## u16, seconds of full thrust left
var ammo: int = 0                           ## u16
var bombs: int = 0                          ## u8
var rockets: int = 0                        ## u8
var hp: int = 0                             ## u16, hull points
var saved_order_kind: int = 0               ## u8 (OrderSpec.Kind of the saved head, 255 = none; the HUD's "resumes on release")


func copy_from(o: PossessAck) -> void:
	entity = o.entity
	epoch = o.epoch
	tick = o.tick
	p = o.p
	v = o.v
	rot = o.rot
	fuel_s = o.fuel_s
	ammo = o.ammo
	bombs = o.bombs
	rockets = o.rockets
	hp = o.hp
	saved_order_kind = o.saved_order_kind
