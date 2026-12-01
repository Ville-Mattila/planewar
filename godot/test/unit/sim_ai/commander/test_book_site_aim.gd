extends GdUnitTestSuite
## AI-55 contract (AI-53 ruling Q2, 05 s7.3, OB6 / BP1): the resolved build site is canonical. `OpeningBook` names the
## `build` step whose resolved site `BookHost.presence` and a paired `order move` read (`site_def`, `site_k`,
## `site_issued`): the presence of a `when: presence` build, its retry move and the `order move` just before it aim at
## that build's candidate `cand_k`; an `order move` with no such build after it aims at the anchor (`site_def` -1).

const HZ: int = Ai23Kit.HZ


class AimHost extends BookHost:
	var near: bool = false
	var aims: Array[String] = []        # "<call>:<site_def>:<site_k>:<site_issued>" at each presence / order call
	var build_out: int = OpeningBook.Out.DONE

	func _seen(kind: String) -> void:
		aims.append("%s:%d:%d:%d" % [kind, site_def, site_k, site_issued])

	func presence(_tok: SiteToken, _def_id: int) -> bool:
		_seen("presence")
		return near

	func affordable(_kind: int, _def_id: int, _n: int) -> bool:
		return true

	func build(_def_id: int, _tok: SiteToken, k: int, _issued: int) -> int:
		next_k = k + 2
		return build_out

	func order(_kind: int, _classes: PackedInt32Array, _tok: SiteToken) -> int:
		_seen("order")
		return OpeningBook.Out.DONE


func _book(steps: Array) -> OpeningBook:
	var errs: Array[String] = []
	var b: OpeningBook = OpeningBook.compile({"id": "aim", "doctrine": "vanguard", "steps": steps}, Ai23Kit.content(), errs)
	assert_array(errs).is_empty()
	return b


func _think(b: OpeningBook, r: BookRun, h: BookHost, tick: int) -> void:
	var c: BookContext = BookContext.new()
	c.size_defs(DefRanges.END)
	c.t_s = float(tick) / float(HZ)
	var _n: int = b.think(r, c, h, tick, HZ, Ai23Kit.params(), 8)


func _pair() -> Array:
	return [{"do": "order", "kind": "move", "unit": "dart|scout", "to": "outpost_site:home_trap", "when": "t>=1"},
		{"do": "build", "def": "outpost", "near": "outpost_site:home_trap", "when": "presence"}]


func test_the_host_default_aims_at_the_anchor() -> void:
	var h: BookHost = BookHost.new()
	assert_int(h.site_def).is_equal(-1)
	assert_int(h.site_k).is_equal(0)
	assert_int(h.site_issued).is_equal(0)


func test_the_paired_move_and_the_presence_aim_at_the_outposts_candidate() -> void:
	var b: OpeningBook = _book(_pair())
	var r: BookRun = BookRun.new(b)
	var h: AimHost = AimHost.new()
	var outpost: int = Ai23Kit.def(&"outpost")
	_think(b, r, h, 2 * HZ)
	assert_array(h.aims).is_equal(["order:%d:0:0" % outpost, "presence:%d:0:0" % outpost])


func test_after_a_rejected_site_presence_and_the_retry_move_aim_at_the_next_candidate() -> void:
	var b: OpeningBook = _book(_pair())
	var r: BookRun = BookRun.new(b)
	var h: AimHost = AimHost.new()
	var outpost: int = Ai23Kit.def(&"outpost")
	h.near = true
	h.build_out = OpeningBook.Out.REJECT   # the sim refused candidate 0 for geometry: the host's next_k is 2
	_think(b, r, h, 2 * HZ)
	assert_int(r.cand_k).is_equal(2)
	h.near = false
	h.aims.clear()
	_think(b, r, h, 3 * HZ)   # arms the retry clock
	var retry: int = int(Ai23Kit.params().presence_retry_s) * HZ
	_think(b, r, h, 3 * HZ + retry + 1)
	var at: String = ":%d:2:0" % outpost
	assert_array(h.aims).is_equal(["presence" + at, "presence" + at, "order" + at])


func test_an_unpaired_move_aims_at_the_anchor() -> void:
	var b: OpeningBook = _book([
		{"do": "order", "kind": "move", "unit": "dart|scout", "to": "contested_field", "when": "t>=1"},
		{"do": "build", "def": "solar_array", "near": "core"}])
	var r: BookRun = BookRun.new(b)
	var h: AimHost = AimHost.new()
	h.site_def = 7   # a stale aim from an earlier step must not leak into this order
	h.site_k = 5
	_think(b, r, h, 2 * HZ)
	assert_array(h.aims).is_equal(["order:-1:0:0"])


func test_a_move_to_another_site_than_the_build_after_it_aims_at_the_anchor() -> void:
	var b: OpeningBook = _book([
		{"do": "order", "kind": "move", "unit": "dart|scout", "to": "contested_field", "when": "t>=1"},
		{"do": "order", "kind": "move", "unit": "dart|scout", "to": "outpost_site:home_trap", "when": "t>=1"},
		{"do": "build", "def": "outpost", "near": "outpost_site:home_trap", "when": "presence"}])
	var r: BookRun = BookRun.new(b)
	var h: AimHost = AimHost.new()
	_think(b, r, h, 2 * HZ)
	var outpost: int = Ai23Kit.def(&"outpost")
	assert_array(h.aims).is_equal(["order:-1:0:0", "order:%d:0:0" % outpost, "presence:%d:0:0" % outpost])


func test_a_non_move_order_before_a_presence_build_aims_at_the_anchor() -> void:
	var b: OpeningBook = _book([
		{"do": "order", "kind": "patrol", "unit": "dart|scout", "to": "core", "when": "t>=1"},
		{"do": "build", "def": "solar_array", "near": "core", "when": "presence"}])
	var r: BookRun = BookRun.new(b)
	var h: AimHost = AimHost.new()
	_think(b, r, h, 2 * HZ)
	assert_array(h.aims).is_equal(["order:-1:0:0", "presence:%d:0:0" % Ai23Kit.def(&"solar_array")])
