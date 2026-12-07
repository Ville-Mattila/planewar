class_name AssistKit extends RefCounted
## Test helper for the assist suites: a ship at height R on the +Y pole, nose along -Z, plus profile builders.

const R: float = 6100.0   # a test position radius; the assists only need |pos| and the up vector


static func ctx(bank: float = 0.0, speed: float = 100.0) -> AssistContext:
	var c: AssistContext = AssistContext.new()
	c.valid = true
	c.pos = Vector3(0.0, R, 0.0)
	c.up = Vector3.UP
	c.basis = Basis(Vector3(0.0, 0.0, -1.0), bank)
	c.vel = -c.basis.z * speed
	c.agl = 100.0
	c.cruise_speed = 110.0
	c.muzzle_speed = 700.0
	return c


static func profile(tier: int, steer: int = AssistProfile.Steer.DIRECT) -> AssistProfile:
	return AssistProfile.build(-1, InputClass.Kind.GAMEPAD, false, {"tier": tier, "steer": steer})


static func raw(pitch: float = 0.0, yaw: float = 0.0, roll: float = 0.0, thrust: float = 0.0, buttons: int = 0) -> PilotInput:
	var r: PilotInput = PilotInput.new()
	r.pitch = pitch
	r.yaw = yaw
	r.roll = roll
	r.thrust = thrust
	r.buttons = buttons
	return r
