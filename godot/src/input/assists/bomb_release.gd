class_name BombRelease extends RefCounted
## Bomb release assist (06 s3.6, R0 C3-23, FULL only): while FIRE2 is held the bomb leaves on the first tick the
## predicted impact is within 15 m of an enemy structure footprint or ground unit (`AssistContext.bomb_hit_predicted`,
## evaluated by `app` with the 06 s6.3 predictor). No other effect: it only withholds FIRE2, never adds it.


## Clears FIRE2 in `out.buttons` unless `hit_predicted`; every other bit and axis is untouched.
static func apply(hit_predicted: bool, out: PilotInput) -> void:
	if not hit_predicted:
		out.buttons &= ~PilotInput.FIRE2
