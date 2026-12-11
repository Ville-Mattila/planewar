class_name SituationReplay extends RefCounted
## AI-21: replays a recorded situation (`SituationCapture` dictionary) through the Dart brain on a `FakeSimView`:
## the captured AiState is restored, the brain thinks once at the captured tick, and the decision is read back.
## Dart family only for now (the other class brains follow when a bug brings a situation for them).


## { "mode", "target", "view": FakeSimView, "state": AiState } after one think of the captured entity.
static func replay(situation: Dictionary) -> Dictionary:
	var fake: FakeSimView = FakeSimView.new()
	fake.terrain = Terrain.new()
	var id: int = fake.load_situation(situation)
	var brain: DartBrain = DartBrain.from_content(DartKit.content(), DartKit.ap(), DartKit.ship(&"dart"), fake.terrain,
		FormationKit.ring2_m())
	var st: AiState = AiState.new()
	var s: int = EntityId.slot(id)
	SituationCapture.apply_state(st, s, SituationCapture.dict(situation, "state"))
	brain.bind_rng(Rng.new(1).fork(&"ai"))
	brain.think_one(id, fake, st, CommandSink.new(), fake.tick())
	return {"mode": st.mode[s], "target": st.target[s], "view": fake, "state": st}
