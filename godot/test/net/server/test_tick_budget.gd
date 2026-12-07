extends GdUnitTestSuite
## NET-15: TickBudget (04 s7, s14): phases close in order with `current` naming the running one, the total covers the
## phases, nearest-rank percentiles over the ring, the window wraps, and export / line carry every phase and row 12.


## Busy work (no clock read in this file, R0 B.17 A-97): returns a value so the loop is not dead code.
func _work(n: int) -> int:
	var acc: int = 0
	for i: int in n:
		acc = (acc * 31 + i) & 0xFFFFFF
	return acc


func test_current_names_the_running_phase_and_ends_none() -> void:
	var b: TickBudget = TickBudget.new()
	assert_int(b.current).is_equal(TickBudget.NONE)
	b.begin()
	for p: int in TickBudget.PHASE_COUNT:
		assert_int(b.current).is_equal(p)
		b.mark(p)
	assert_int(b.current).is_equal(TickBudget.NONE)
	b.end()
	assert_int(b.ticks).is_equal(1)
	assert_int(TickBudget.NAMES.size()).is_equal(TickBudget.PHASE_COUNT)


func test_phase_times_add_up_to_at_most_the_total_and_land_in_their_phase() -> void:
	var b: TickBudget = TickBudget.new()
	var sink: int = 0
	for _t: int in 5:
		b.begin()
		for p: int in TickBudget.PHASE_COUNT:
			if p == TickBudget.Phase.SIM:
				sink += _work(200000)
			b.mark(p)
		b.end()
	assert_int(sink).is_greater(0)
	var sum: int = 0
	for p: int in TickBudget.PHASE_COUNT:
		sum += b.last_us[p]
	assert_int(b.last_us[TickBudget.TOTAL]).is_greater_equal(sum)
	for p: int in TickBudget.PHASE_COUNT:
		if p != TickBudget.Phase.SIM:
			assert_int(b.percentile_us(TickBudget.Phase.SIM, 0.5)).is_greater(b.percentile_us(p, 0.5))


func test_percentiles_are_nearest_rank_over_a_wrapping_window() -> void:
	var b: TickBudget = TickBudget.new()
	assert_int(b.percentile_us(TickBudget.TOTAL, 0.95)).is_equal(0)
	for _t: int in TickBudget.WINDOW + 10:
		b.begin()
		for p: int in TickBudget.PHASE_COUNT:
			b.mark(p)
		b.end()
	assert_int(b.ticks).is_equal(TickBudget.WINDOW + 10)
	assert_int(b.percentile_us(TickBudget.Phase.POLL, 0.5)).is_less_equal(b.percentile_us(TickBudget.Phase.POLL, 0.95))
	assert_int(b.percentile_us(TickBudget.Phase.POLL, 0.95)).is_less_equal(b.percentile_us(TickBudget.Phase.POLL, 1.0))
	assert_int(b.percentile_us(-1, 0.5)).is_equal(0)
	assert_int(b.percentile_us(TickBudget.TOTAL + 1, 0.5)).is_equal(0)


func test_export_and_line_carry_every_phase() -> void:
	var b: TickBudget = TickBudget.new()
	b.begin()
	for p: int in TickBudget.PHASE_COUNT:
		b.mark(p)
	b.end()
	var ex: Dictionary = b.export()
	assert_int(int(ex["ticks"])).is_equal(1)
	for nm: String in TickBudget.NAMES:
		assert_bool(ex.has(nm)).is_true()
		var row: Dictionary = ex[nm]
		for k: String in ["last_us", "p50_us", "p95_us", "max_us"]:
			assert_bool(row.has(k)).is_true()
	assert_bool(ex.has("total")).is_true()
	assert_bool(ex.has("row12_p95_us")).is_true()
	var line: String = b.line()
	for nm: String in TickBudget.NAMES:
		assert_str(line).contains(" %s=" % nm)
	assert_str(line).contains(" row12_p95=")
