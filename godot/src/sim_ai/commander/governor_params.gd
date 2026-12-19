class_name GovernorParams extends RefCounted
## The CommandGovernor's numbers per tier (05 s7.8, AI-28): the cap per think, the rate per minute and the human-order lock
## are the `bot_profiles` tier rows' (`BotProfileDef`; the rows are authoritative, R0 A-182), the dedupe window is the
## `opening_book` block's `dedupe_s`. Session configuration, read once; `from_content` is null when a tier row is missing or
## has a zero cap or rate. Tier index = `ProductionParams.TIERS` order (easy, normal, hard, brutal).

var tick_hz: int = 0
var rate_per_min: PackedInt32Array = PackedInt32Array()    ## by tier: the promised commands per minute (sliding 60 s)
var cap_per_think: PackedInt32Array = PackedInt32Array()   ## by tier: the token bucket's capacity
var lock_ticks: PackedInt32Array = PackedInt32Array()      ## by tier: `human_order_lock_s` in ticks
var dedupe_ticks: int = 0                                  ## the same command inside this window is dropped (10 s)
var max_rate: int = 0                                      ## the largest `rate_per_min`: the stride of the governor's rings


static func from_content(c: ContentSet, book: BookParams) -> GovernorParams:
	var p: GovernorParams = GovernorParams.new()
	p.tick_hz = c.rules.tick_hz
	p.dedupe_ticks = roundi(book.dedupe_s * float(p.tick_hz))
	for id: String in ProductionParams.TIERS:
		var row: BotProfileDef = null
		for b: BotProfileDef in c.bot_profiles:
			if String(b.id) == id:
				row = b
		if row == null or row.max_commands_per_min < 1 or row.max_commands_per_think < 1:
			return null
		var _a: bool = p.rate_per_min.push_back(row.max_commands_per_min)
		var _b: bool = p.cap_per_think.push_back(row.max_commands_per_think)
		var _c: bool = p.lock_ticks.push_back(roundi(row.human_order_lock_s * float(p.tick_hz)))
		p.max_rate = maxi(p.max_rate, row.max_commands_per_min)
	return p if p.dedupe_ticks > 0 else null
