class_name SpectatorLoad extends RefCounted
## NET-26 test helper: the 04 s4.5 scene (ServerCanon, one player client) with `slugs` live slugs and `guided` bombs and
## rockets topped up between ticks, and one delayed spectator with a Tactical camera on team 0's base.

const GUIDED: int = 60                      ## 04 s4.5: replicated projectiles

var canon: ServerCanon = ServerCanon.new()
var s: SpectatorRig
var cs: ClientSession
var slugs: int
var guided: int
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _init(p_slugs: int, p_guided: int = GUIDED) -> void:
	slugs = p_slugs
	guided = p_guided
	_rng.seed = 26
	var _ok: bool = canon.build(1, 0)
	s = SpectatorRig.new(canon.rig)
	cs = s.add()
	s.step(4)
	s.endpoints[0].send(LocalTransport.CLIENT_CONN, Protocol.CH_CONTROL, ServerCanon.hint(0), true)


func step() -> void:
	_top_up()
	s.step()


func _top_up() -> void:
	var w: SimWorld = canon.world.world
	var ps: ProjectileStore = w.projectiles()
	var live: int = 0
	var flying: int = 0
	for i: int in ps.live:
		if ps.kind[i] == ProjectileStore.SLUG:
			live += 1
		else:
			flying += 1
	for _k: int in slugs - live:
		_fire(w, &"slug_light")
	for _k: int in guided - flying:
		_fire(w, &"bomb")


func _fire(w: SimWorld, def: StringName) -> void:
	var ships: PackedInt32Array = canon.world.ships
	var from: int = ships[_rng.randi_range(0, ships.size() - 1)]
	var pd: ProjectileDef = WorldTestKit.content().projectiles[int(WorldTestKit.content().projectile_index[def]) - DefRanges.PROJECTILE_BASE]
	var dir: Vector3 = Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0)).normalized()
	var st: EntityStore = w.store()
	var id: int = WorldTestKit.projectile(w, def, st.pos[from] + dir * 8.0, st.vel[from] + dir * maxf(pd.speed_mps, 1.0),
			st.team[from], pd.lifetime_s)
	if id == EntityId.NULL_ID:
		return
	var i: int = w.projectiles().index_of(id)
	w.projectiles().shooter[i] = st.id_of(from)
	if def == &"bomb":
		w.projectiles().kind[i] = ProjectileStore.BOMB
