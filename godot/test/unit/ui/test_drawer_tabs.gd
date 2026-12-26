extends GdUnitTestSuite
## APP-05: the drawer's BUILD and UNITS tabs show their whole word in both profiles.

const SCENE: String = "res://scenes/ui/production_drawer.tscn"


func test_the_tab_words_fit_their_tabs(profile: UiScale.Profile, test_parameters := [[UiScale.Profile.COMPACT], [UiScale.Profile.REGULAR]]) -> void:
	var drawer: ProductionDrawer = auto_free((load(SCENE) as PackedScene).instantiate())
	add_child(drawer)
	drawer.set_profile(profile)
	var tabs: int = 0
	for child: Node in drawer.get_children():
		var b: Button = child as Button
		if b == null or b is DrawerTile:
			continue
		tabs += 1
		b.clip_text = false
		var need: float = b.get_minimum_size().x
		print("tab ", b.text, " needs ", need, " of ", DrawerLayout.tab_w_du(profile))
		assert_float(need).is_less_equal(DrawerLayout.tab_w_du(profile))
	assert_int(tabs).is_equal(2)
