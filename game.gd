extends Node3D
# Run Speed - the 3D city. Host is authoritative for shops, heat and police.
# Game logic runs on a flat 2D plane in metres (x, z); visuals are 3D.

const PlayerScript := preload("res://player.gd")

const K := 1.0 / 16.0  # layout pixels -> metres
const WORLD := Vector2(150.0, 100.0)
const FENCE_POS := Vector2(75.0, 50.0)
const SAFE_R := 6.9
const POLICE_SPEED := 6.4
const POLICE_R := 0.9
const ARREST_DIST := 1.6
const DOOR_RANGE := 4.0
const RESTOCK_TIME := 90.0
const ALARM_TIME := 20.0
const MAX_HEAT := 5
const COLORS := [
	Color(0.95, 0.3, 0.3), Color(0.3, 0.7, 1.0),
	Color(0.4, 0.9, 0.4), Color(1.0, 0.8, 0.2),
	Color(0.8, 0.4, 1.0), Color(1.0, 0.55, 0.2),
	Color(0.3, 0.9, 0.9), Color(0.9, 0.9, 0.9),
]
const WP_X := [5.0, 31.25, 75.0, 115.625, 145.0]
const WP_Y := [27.8125, 50.0, 70.625]

var headless := false
var buildings: Array[Rect2] = []
var building_h: Array = []
var shops: Array = []
var shop_robbed: Array = []
var shop_timer: Array = []
var shop_alarm: Array = []
var shop_alarm_t: Array = []
var shop_mats: Array = []
var door_mats: Array = []
var beams: Array = []

var heat := 0
var heat_timer := 0.0
var police_pos := PackedVector2Array()
var police_nodes: Array = []
var last_sent_police := 0
var immune := {}

var players := {}
var local_player = null
var players_root: Node3D

var feed: Array = []  # [text, ttl]
var info_label: Label
var stamina_bar: ProgressBar
var prompt_label: Label
var feed_label: Label
var team_label: Label
var hint_label: Label
var minimap: Control


func _ready() -> void:
	headless = DisplayServer.get_name() == "headless"
	_define_world()
	_build_collisions()
	if not headless:
		_build_visuals()

	players_root = Node3D.new()
	players_root.name = "Players"
	add_child(players_root)

	_sync_player_nodes()
	Net.players_changed.connect(_sync_player_nodes)
	if not multiplayer.is_server():
		request_world.rpc_id(1)

	if not headless:
		_build_hud()
	Net.server_lost.connect(_to_menu)


# ---------------------------------------------------------------- world

func _rk(x: float, y: float, w: float, h: float) -> Rect2:
	return Rect2(x * K, y * K, w * K, h * K)


func _define_world() -> void:
	shops = [
		{"name": "GOLD", "rect": _rk(150, 150, 300, 220), "door": Vector2(300, 405) * K, "value": 2500, "color": Color(0.95, 0.78, 0.2)},
		{"name": "DIAMOND", "rect": _rk(550, 150, 300, 220), "door": Vector2(700, 405) * K, "value": 4000, "color": Color(0.45, 0.85, 1.0)},
		{"name": "PHONES", "rect": _rk(1400, 150, 300, 220), "door": Vector2(1550, 405) * K, "value": 1500, "color": Color(0.5, 0.55, 0.9)},
		{"name": "BANK", "rect": _rk(1900, 150, 320, 220), "door": Vector2(2060, 405) * K, "value": 6000, "color": Color(0.6, 0.75, 0.55)},
		{"name": "WATCHES", "rect": _rk(150, 1230, 300, 220), "door": Vector2(300, 1195) * K, "value": 3000, "color": Color(0.85, 0.45, 0.35)},
		{"name": "CASINO", "rect": _rk(1900, 1190, 320, 260), "door": Vector2(2060, 1155) * K, "value": 8000, "color": Color(0.8, 0.3, 0.7)},
	]
	for s in shops:
		buildings.append(s["rect"])
		building_h.append(9.0)
		shop_robbed.append(false)
		shop_timer.append(0.0)
		shop_alarm.append(false)
		shop_alarm_t.append(0.0)

	var fillers := [
		_rk(950, 150, 300, 220), _rk(550, 1230, 300, 220), _rk(1400, 1230, 300, 220),
		_rk(150, 520, 260, 200), _rk(2000, 520, 260, 200),
		_rk(150, 880, 260, 200), _rk(2000, 880, 260, 200),
		_rk(600, 560, 260, 160), _rk(1540, 560, 260, 160),
		_rk(600, 880, 260, 160), _rk(1540, 880, 260, 160),
	]
	var n := 0
	for r in fillers:
		buildings.append(r)
		building_h.append(6.0 + float((n * 7) % 5) * 2.0)
		n += 1


func _add_box_shape(body: StaticBody3D, pos: Vector3, size: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	cs.position = pos
	body.add_child(cs)


func _build_collisions() -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 2
	body.collision_mask = 0
	add_child(body)
	for i in buildings.size():
		var r: Rect2 = buildings[i]
		var h: float = building_h[i]
		_add_box_shape(body, Vector3(r.get_center().x, h / 2.0, r.get_center().y), Vector3(r.size.x, h, r.size.y))
	var t := 5.0
	var hg := 12.0
	_add_box_shape(body, Vector3(WORLD.x / 2.0, hg / 2.0, -t / 2.0), Vector3(WORLD.x + 2.0 * t, hg, t))
	_add_box_shape(body, Vector3(WORLD.x / 2.0, hg / 2.0, WORLD.y + t / 2.0), Vector3(WORLD.x + 2.0 * t, hg, t))
	_add_box_shape(body, Vector3(-t / 2.0, hg / 2.0, WORLD.y / 2.0), Vector3(t, hg, WORLD.y))
	_add_box_shape(body, Vector3(WORLD.x + t / 2.0, hg / 2.0, WORLD.y / 2.0), Vector3(t, hg, WORLD.y))


func nearest_shop_in_range(pos: Vector2) -> int:
	for i in shops.size():
		if pos.distance_to(shops[i]["door"]) < DOOR_RANGE:
			return i
	return -1


func shop_time(i: int) -> float:
	return 2.5 + float(shops[i]["value"]) / 1500.0


func in_fence(pos: Vector2) -> bool:
	return pos.distance_to(FENCE_POS) < SAFE_R


# ---------------------------------------------------------------- visuals

func _mat(c: Color, glow := false, a := 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(c.r, c.g, c.b, a)
	if a < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if glow:
		m.emission_enabled = true
		m.emission = c
		m.emission_energy_multiplier = 1.5
	m.roughness = 0.9
	return m


func _box(pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	add_child(mi)
	return mi


func _build_visuals() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55.0, 40.0, 0.0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	add_child(sun)

	# ground (asphalt) + lane dashes
	_box(Vector3(WORLD.x / 2.0, -0.1, WORLD.y / 2.0), Vector3(WORLD.x + 40.0, 0.2, WORLD.y + 40.0), _mat(Color(0.14, 0.15, 0.17)))
	var dash_mat := _mat(Color(0.8, 0.8, 0.8))
	for x in range(0, 150, 5):
		_box(Vector3(x + 1.25, 0.02, 50.0), Vector3(2.5, 0.03, 0.25), dash_mat)
	for z in range(28, 73, 5):
		_box(Vector3(75.0, 0.02, z + 1.25), Vector3(0.25, 0.03, 2.5), dash_mat)

	# sidewalks + buildings
	var walk_mat := _mat(Color(0.3, 0.31, 0.34))
	for i in buildings.size():
		var r: Rect2 = buildings[i]
		var h: float = building_h[i]
		var c := r.get_center()
		_box(Vector3(c.x, 0.09, c.y), Vector3(r.size.x + 1.6, 0.18, r.size.y + 1.6), walk_mat)
		if i >= shops.size():
			var shade := 0.32 + float((i * 5) % 4) * 0.04
			_box(Vector3(c.x, h / 2.0, c.y), Vector3(r.size.x, h, r.size.y), _mat(Color(shade, shade + 0.02, shade + 0.08)))

	# shops: coloured building, sign, door marker, beacon
	for i in shops.size():
		var s: Dictionary = shops[i]
		var r: Rect2 = s["rect"]
		var h: float = building_h[i]
		var c := r.get_center()
		var m := _mat(s["color"])
		shop_mats.append(m)
		_box(Vector3(c.x, h / 2.0, c.y), Vector3(r.size.x, h, r.size.y), m)

		var lb := Label3D.new()
		lb.text = s["name"]
		lb.font_size = 64
		lb.pixel_size = 0.025
		lb.outline_size = 16
		lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lb.position = Vector3(c.x, h + 2.2, c.y)
		add_child(lb)

		var door: Vector2 = s["door"]
		var dm := _mat(Color.YELLOW, true)
		door_mats.append(dm)
		var disc := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 1.3
		cyl.bottom_radius = 1.3
		cyl.height = 0.08
		disc.mesh = cyl
		disc.material_override = dm
		disc.position = Vector3(door.x, 0.1, door.y)
		add_child(disc)

		var beam := MeshInstance3D.new()
		var bc := CylinderMesh.new()
		bc.top_radius = 0.5
		bc.bottom_radius = 0.5
		bc.height = 14.0
		beam.mesh = bc
		beam.material_override = _mat(Color(1.0, 0.9, 0.2), true, 0.25)
		beam.position = Vector3(door.x, 7.0, door.y)
		add_child(beam)
		beams.append(beam)

	# fence (safe zone)
	var fz := MeshInstance3D.new()
	var fc := CylinderMesh.new()
	fc.top_radius = SAFE_R
	fc.bottom_radius = SAFE_R
	fc.height = 0.1
	fz.mesh = fc
	fz.material_override = _mat(Color(0.2, 0.9, 0.3), true, 0.35)
	fz.position = Vector3(FENCE_POS.x, 0.08, FENCE_POS.y)
	add_child(fz)
	var fl := Label3D.new()
	fl.text = "FENCE - SELL LOOT / SAFE ZONE"
	fl.font_size = 64
	fl.pixel_size = 0.02
	fl.outline_size = 16
	fl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	fl.modulate = Color(0.6, 1.0, 0.7)
	fl.position = Vector3(FENCE_POS.x, 5.0, FENCE_POS.y)
	add_child(fl)

	_apply_shop_visuals()


func _apply_shop_visuals() -> void:
	if headless or shop_mats.is_empty():
		return
	for i in shops.size():
		var col: Color = shops[i]["color"]
		var robbed: bool = shop_robbed[i]
		shop_mats[i].albedo_color = col.darkened(0.65) if robbed else col
		var dc := Color(0.3, 0.3, 0.3) if robbed else Color.YELLOW
		door_mats[i].albedo_color = dc
		door_mats[i].emission = dc
		beams[i].visible = not robbed


func _make_police() -> Node3D:
	var n := Node3D.new()
	add_child(n)
	var body := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 0.4
	cm.height = 1.8
	body.mesh = cm
	body.material_override = _mat(Color(0.1, 0.2, 0.75))
	body.position = Vector3(0.0, 0.9, 0.0)
	n.add_child(body)
	var lm := _mat(Color.RED, true)
	var bar := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.6, 0.14, 0.25)
	bar.mesh = bm
	bar.material_override = lm
	bar.position = Vector3(0.0, 2.05, 0.0)
	n.add_child(bar)
	n.set_meta("lm", lm)
	return n


func _update_police_nodes() -> void:
	while police_nodes.size() < police_pos.size():
		police_nodes.append(_make_police())
	while police_nodes.size() > police_pos.size():
		var old: Node3D = police_nodes.pop_back()
		old.queue_free()
	var flash := int(Time.get_ticks_msec() / 200.0) % 2 == 0
	var c := Color(1.0, 0.1, 0.1) if flash else Color(0.2, 0.5, 1.0)
	for i in police_pos.size():
		var n: Node3D = police_nodes[i]
		n.position = Vector3(police_pos[i].x, 0.0, police_pos[i].y)
		var lm: StandardMaterial3D = n.get_meta("lm")
		lm.albedo_color = c
		lm.emission = c


# ---------------------------------------------------------------- HUD

func _label(fs: int) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", fs)
	l.add_theme_color_override("font_color", Color.WHITE)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)
	return l


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	info_label = _label(22)
	info_label.position = Vector2(16, 12)
	layer.add_child(info_label)

	stamina_bar = ProgressBar.new()
	stamina_bar.position = Vector2(16, 108)
	stamina_bar.custom_minimum_size = Vector2(220, 16)
	stamina_bar.show_percentage = false
	stamina_bar.max_value = 100.0
	layer.add_child(stamina_bar)

	minimap = Control.new()
	minimap.position = Vector2(16, 140)
	minimap.custom_minimum_size = Vector2(220, 147)
	minimap.size = Vector2(220, 147)
	minimap.draw.connect(_draw_minimap)
	layer.add_child(minimap)

	prompt_label = _label(26)
	prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	prompt_label.custom_minimum_size = Vector2(800, 40)
	layer.add_child(prompt_label)

	feed_label = _label(20)
	feed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	feed_label.custom_minimum_size = Vector2(520, 0)
	layer.add_child(feed_label)

	team_label = _label(18)
	team_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	team_label.custom_minimum_size = Vector2(520, 0)
	layer.add_child(team_label)

	hint_label = _label(16)
	hint_label.text = "WASD move  |  Mouse look  |  Shift sprint  |  E rob / sell  |  Esc menu"
	layer.add_child(hint_label)

	var cross := _label(26)
	cross.text = "+"
	cross.name = "Cross"
	layer.add_child(cross)


func _draw_minimap() -> void:
	var m := minimap
	var s := m.size.x / WORLD.x
	m.draw_rect(Rect2(Vector2.ZERO, m.size), Color(0, 0, 0, 0.55))
	for r in buildings:
		m.draw_rect(Rect2(r.position * s, r.size * s), Color(0.4, 0.42, 0.5))
	for i in shops.size():
		var r: Rect2 = shops[i]["rect"]
		var col: Color = shops[i]["color"]
		if shop_robbed[i]:
			col = col.darkened(0.7)
		m.draw_rect(Rect2(r.position * s, r.size * s), col)
	m.draw_circle(FENCE_POS * s, SAFE_R * s, Color(0.2, 0.9, 0.3, 0.5))
	for q in police_pos:
		m.draw_circle(q * s, 2.5, Color(0.2, 0.4, 1.0))
	for id in players:
		var p = players[id]
		m.draw_circle(p.p2() * s, 3.5, p.color)
		if p == local_player:
			m.draw_arc(p.p2() * s, 5.0, 0.0, TAU, 16, Color.WHITE, 1.5)


func _prompt_text() -> String:
	if local_player == null:
		return ""
	var p = local_player
	if p.stunned > 0.0:
		return "BUSTED! You lost your loot..."
	var i := nearest_shop_in_range(p.p2())
	if i >= 0:
		var nm: String = shops[i]["name"]
		if shop_robbed[i]:
			return "%s is empty - it restocks soon" % nm
		if p.rob_target == i:
			return "Robbing %s... %d%%" % [nm, int(100.0 * p.rob_progress / shop_time(i))]
		return "Hold E to rob %s (%.1fs, $%d)" % [nm, shop_time(i), shops[i]["value"]]
	if in_fence(p.p2()):
		if p.bag > 0:
			return "Press E to sell loot ($%d)" % p.bag
		return "Safe zone - police can't touch you here"
	return ""


func _update_hud(delta: float) -> void:
	var vp := get_viewport().get_visible_rect().size
	if local_player:
		info_label.text = "CASH  $%d\nBAG   $%d\nWANTED  %s" % [
			local_player.cash, local_player.bag,
			"|".repeat(heat) + ".".repeat(MAX_HEAT - heat)]
		stamina_bar.value = local_player.stamina
	prompt_label.text = _prompt_text()
	prompt_label.position = Vector2((vp.x - 800.0) / 2.0, vp.y - 110.0)
	hint_label.position = Vector2(16, vp.y - 34.0)
	var cross: Label = info_label.get_parent().get_node("Cross")
	cross.position = vp / 2.0 - Vector2(7, 18)

	for i in range(feed.size() - 1, -1, -1):
		feed[i][1] -= delta
		if feed[i][1] <= 0.0:
			feed.remove_at(i)
	var lines := PackedStringArray()
	for f in feed.slice(maxi(0, feed.size() - 5)):
		lines.append(f[0])
	feed_label.text = "\n".join(lines)
	feed_label.position = Vector2(vp.x - 536.0, 12.0)

	var tl := PackedStringArray()
	for id in players:
		var p = players[id]
		tl.append("%s   $%d   (bag $%d)" % [p.pname, p.cash, p.bag])
	team_label.text = "\n".join(tl)
	team_label.position = Vector2(vp.x - 536.0, vp.y - 220.0)


func _process(delta: float) -> void:
	if headless:
		return
	_update_police_nodes()
	_update_hud(delta)
	minimap.queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_to_menu()


func _to_menu() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	Net.leave()
	get_tree().change_scene_to_file("res://main_menu.tscn")


func _sync_player_nodes() -> void:
	# spawn players that joined, remove players that left
	var ids: Array = Net.players.keys()
	ids.sort()
	for id in ids:
		if players.has(id):
			continue
		var idx := players.size()
		var p = PlayerScript.new()
		p.game = self
		p.setup(id, str(Net.players[id]), COLORS[idx % COLORS.size()])
		p.position = Vector3(FENCE_POS.x + randf_range(-3.0, 3.0), 0.0, FENCE_POS.y + randf_range(1.5, 4.5))
		players_root.add_child(p)
		players[id] = p
		if id == multiplayer.get_unique_id():
			local_player = p
	for id in players.keys():
		if not Net.players.has(id):
			players[id].queue_free()
			players.erase(id)


# ---------------------------------------------------------------- RPCs

@rpc("any_peer", "call_local", "reliable")
func request_start_rob(i: int) -> void:
	if multiplayer.is_server():
		_server_start_rob(i)


@rpc("any_peer", "call_local", "reliable")
func request_finish_rob(i: int) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		sender = 1
	_server_finish_rob(sender, i)


func _server_start_rob(i: int) -> void:
	if i < 0 or i >= shops.size() or shop_robbed[i] or shop_alarm[i]:
		return
	shop_alarm[i] = true
	shop_alarm_t[i] = ALARM_TIME
	_add_heat(1)
	announce.rpc("ALARM! %s is being robbed!" % shops[i]["name"])


func _server_finish_rob(sender: int, i: int) -> void:
	if i < 0 or i >= shops.size() or shop_robbed[i]:
		return
	var p = players.get(sender)
	if p == null or p.p2().distance_to(shops[i]["door"]) > 7.5:
		return
	shop_robbed[i] = true
	shop_timer[i] = RESTOCK_TIME
	set_shop_state.rpc(i, true)
	if sender < 0:
		p.add_loot(int(shops[i]["value"]))
	else:
		give_loot.rpc_id(sender, int(shops[i]["value"]))
	announce.rpc("%s robbed %s for $%d!" % [p.pname, shops[i]["name"], shops[i]["value"]])
	_add_heat(1)


@rpc("any_peer", "reliable")
func request_world() -> void:
	if not multiplayer.is_server():
		return
	sync_world.rpc_id(multiplayer.get_remote_sender_id(), shop_robbed, heat)


@rpc("authority", "call_remote", "reliable")
func sync_world(robbed: Array, h: int) -> void:
	shop_robbed = robbed
	heat = h
	_apply_shop_visuals()


@rpc("authority", "call_local", "reliable")
func give_loot(v: int) -> void:
	if local_player:
		local_player.add_loot(v)


@rpc("authority", "call_local", "reliable")
func set_shop_state(i: int, robbed: bool) -> void:
	shop_robbed[i] = robbed
	if multiplayer.is_server() and not robbed:
		shop_alarm[i] = false
	_apply_shop_visuals()


@rpc("authority", "call_local", "reliable")
func sync_heat(h: int) -> void:
	heat = h


@rpc("authority", "call_remote", "unreliable")
func sync_police(arr: PackedVector2Array) -> void:
	police_pos = arr


@rpc("authority", "call_local", "reliable")
func announce(msg: String) -> void:
	feed.append([msg, 6.0])


@rpc("authority", "call_local", "reliable")
func player_arrested() -> void:
	if local_player:
		local_player.on_arrested()


# ---------------------------------------------------------------- server logic

func _add_heat(n: int) -> void:
	heat = mini(MAX_HEAT, heat + n)
	heat_timer = 0.0
	sync_heat.rpc(heat)


func _physics_process(delta: float) -> void:
	if not multiplayer.is_server():
		return

	for i in shops.size():
		if shop_robbed[i]:
			shop_timer[i] -= delta
			if shop_timer[i] <= 0.0:
				set_shop_state.rpc(i, false)
		if shop_alarm[i]:
			shop_alarm_t[i] -= delta
			if shop_alarm_t[i] <= 0.0:
				shop_alarm[i] = false

	for id in immune.keys():
		immune[id] -= delta
		if immune[id] <= 0.0:
			immune.erase(id)

	if heat > 0:
		heat_timer += delta
		if heat_timer >= 30.0:
			heat_timer = 0.0
			heat -= 1
			sync_heat.rpc(heat)

	var want := heat * 2
	while police_pos.size() < want:
		police_pos.append(_spawn_point())
	while police_pos.size() > want:
		police_pos.remove_at(police_pos.size() - 1)

	for i in police_pos.size():
		_move_police(i, delta)
	_check_arrests()

	if police_pos.size() > 0 or last_sent_police > 0:
		sync_police.rpc(police_pos)
	last_sent_police = police_pos.size()


func _spawn_point() -> Vector2:
	var c: Array = [
		Vector2(60, 800), Vector2(2340, 800), Vector2(1200, 60), Vector2(1200, 1540),
		Vector2(60, 60), Vector2(2340, 60), Vector2(60, 1540), Vector2(2340, 1540),
	]
	var base: Vector2 = c.pick_random()
	return (base + Vector2(randf_range(-30.0, 30.0), randf_range(-30.0, 30.0))) * K


func _blocked(p: Vector2) -> bool:
	if not Rect2(0.6, 0.6, WORLD.x - 1.2, WORLD.y - 1.2).has_point(p):
		return true
	for r in buildings:
		if r.grow(POLICE_R).has_point(p):
			return true
	return false


func _move_police(i: int, dt: float) -> void:
	var pos := police_pos[i]
	var target := Vector2.ZERO
	var found := false
	var best := INF
	for id in players:
		var pp: Vector2 = players[id].p2()
		if in_fence(pp):
			continue
		var d := pos.distance_to(pp)
		if d < best:
			best = d
			target = pp
			found = true
	if not found:
		return

	var dir := (target - pos).normalized()
	var step := POLICE_SPEED * dt

	var nx := pos + Vector2(dir.x * step, 0.0)
	if not _blocked(nx):
		pos = nx
	else:
		var sy := -1.0 if dir.y < 0.0 else 1.0
		var alt := pos + Vector2(0.0, sy * step)
		if not _blocked(alt):
			pos = alt

	var ny := pos + Vector2(0.0, dir.y * step)
	if not _blocked(ny):
		pos = ny
	else:
		var sx := -1.0 if dir.x < 0.0 else 1.0
		var alt2 := pos + Vector2(sx * step, 0.0)
		if not _blocked(alt2):
			pos = alt2

	police_pos[i] = pos


func _check_arrests() -> void:
	for id in players.keys():
		var p = players[id]
		var pp: Vector2 = p.p2()
		if in_fence(pp) or immune.has(id):
			continue
		for q in police_pos:
			if q.distance_to(pp) < ARREST_DIST:
				immune[id] = 5.0
				if id < 0:
					p.on_arrested()
				else:
					player_arrested.rpc_id(id)
				announce.rpc("%s was busted by the police!" % p.pname)
				break


# ---------------------------------------------------------------- bot helpers

func available_shops() -> Array:
	var out: Array = []
	for i in shops.size():
		if not shop_robbed[i]:
			out.append(i)
	return out


func nearest_police_dist(pos: Vector2) -> float:
	var best := INF
	for q in police_pos:
		best = minf(best, q.distance_to(pos))
	return best


@warning_ignore("integer_division")
func _wp_pos(n: int) -> Vector2:
	return Vector2(WP_X[n / 3], WP_Y[n % 3])


func _nearest_wp(pos: Vector2) -> int:
	var best := 0
	var bd := INF
	for n in 15:
		var d := pos.distance_to(_wp_pos(n))
		if d < bd:
			bd = d
			best = n
	return best


@warning_ignore("integer_division")
func find_path(from: Vector2, to: Vector2) -> Array:
	# streets form a clear grid; breadth-first search over its crossings
	var s := _nearest_wp(from)
	var g := _nearest_wp(to)
	var prev := {s: -1}
	var queue: Array = [s]
	while not queue.is_empty():
		var cur: int = queue.pop_front()
		if cur == g:
			break
		var ix := cur / 3
		var iy := cur % 3
		var nb: Array = []
		if ix > 0:
			nb.append(cur - 3)
		if ix < 4:
			nb.append(cur + 3)
		if iy > 0:
			nb.append(cur - 1)
		if iy < 2:
			nb.append(cur + 1)
		for n in nb:
			if not prev.has(n):
				prev[n] = cur
				queue.append(n)
	var rev: Array = []
	var c: int = g
	while c != -1:
		rev.append(_wp_pos(c))
		c = prev[c]
	rev.reverse()
	rev.append(to)
	return rev
