extends Node2D
# Run Speed - the city. Host is authoritative for shops, heat and police.

const PlayerScript := preload("res://player.gd")

const WORLD := Vector2(2400, 1600)
const FENCE_POS := Vector2(1200, 800)
const SAFE_R := 110.0
const POLICE_SPEED := 205.0
const POLICE_R := 14.0
const ARREST_DIST := 26.0
const RESTOCK_TIME := 90.0
const ALARM_TIME := 20.0
const MAX_HEAT := 5
const COLORS := [
	Color(0.95, 0.3, 0.3), Color(0.3, 0.7, 1.0),
	Color(0.4, 0.9, 0.4), Color(1.0, 0.8, 0.2),
]

var buildings: Array[Rect2] = []
var shops: Array = []
var shop_robbed: Array = []
var shop_timer: Array = []
var shop_alarm: Array = []
var shop_alarm_t: Array = []

var heat := 0
var heat_timer := 0.0
var police_pos := PackedVector2Array()
var last_sent_police := 0
var immune := {}

var players := {}
var local_player = null
var players_root: Node2D

var feed: Array = []  # [text, ttl]
var info_label: Label
var stamina_bar: ProgressBar
var prompt_label: Label
var feed_label: Label
var team_label: Label
var hint_label: Label


func _ready() -> void:
	_define_world()
	_build_collisions()

	players_root = Node2D.new()
	players_root.name = "Players"
	add_child(players_root)

	_sync_player_nodes()
	Net.players_changed.connect(_sync_player_nodes)
	if not multiplayer.is_server():
		request_world.rpc_id(1)

	_build_hud()
	Net.server_lost.connect(_to_menu)


# ---------------------------------------------------------------- world

func _define_world() -> void:
	shops = [
		{"name": "GOLD", "rect": Rect2(150, 150, 300, 220), "door": Vector2(300, 405), "value": 2500, "color": Color(0.95, 0.78, 0.2)},
		{"name": "DIAMOND", "rect": Rect2(550, 150, 300, 220), "door": Vector2(700, 405), "value": 4000, "color": Color(0.45, 0.85, 1.0)},
		{"name": "PHONES", "rect": Rect2(1400, 150, 300, 220), "door": Vector2(1550, 405), "value": 1500, "color": Color(0.5, 0.55, 0.9)},
		{"name": "BANK", "rect": Rect2(1900, 150, 320, 220), "door": Vector2(2060, 405), "value": 6000, "color": Color(0.6, 0.75, 0.55)},
		{"name": "WATCHES", "rect": Rect2(150, 1230, 300, 220), "door": Vector2(300, 1195), "value": 3000, "color": Color(0.85, 0.45, 0.35)},
		{"name": "CASINO", "rect": Rect2(1900, 1190, 320, 260), "door": Vector2(2060, 1155), "value": 8000, "color": Color(0.8, 0.3, 0.7)},
	]
	for s in shops:
		buildings.append(s["rect"])
		shop_robbed.append(false)
		shop_timer.append(0.0)
		shop_alarm.append(false)
		shop_alarm_t.append(0.0)

	var fillers := [
		Rect2(950, 150, 300, 220), Rect2(550, 1230, 300, 220), Rect2(1400, 1230, 300, 220),
		Rect2(150, 520, 260, 200), Rect2(2000, 520, 260, 200),
		Rect2(150, 880, 260, 200), Rect2(2000, 880, 260, 200),
		Rect2(600, 560, 260, 160), Rect2(1540, 560, 260, 160),
		Rect2(600, 880, 260, 160), Rect2(1540, 880, 260, 160),
	]
	for r in fillers:
		buildings.append(r)


func _build_collisions() -> void:
	var body := StaticBody2D.new()
	body.collision_layer = 2
	body.collision_mask = 0
	add_child(body)
	for r in buildings:
		_add_rect_shape(body, r)
	var t := 200.0
	_add_rect_shape(body, Rect2(-t, -t, WORLD.x + 2.0 * t, t))
	_add_rect_shape(body, Rect2(-t, WORLD.y, WORLD.x + 2.0 * t, t))
	_add_rect_shape(body, Rect2(-t, 0, t, WORLD.y))
	_add_rect_shape(body, Rect2(WORLD.x, 0, t, WORLD.y))


func _add_rect_shape(body: StaticBody2D, r: Rect2) -> void:
	var cs := CollisionShape2D.new()
	var rs := RectangleShape2D.new()
	rs.size = r.size
	cs.shape = rs
	cs.position = r.get_center()
	body.add_child(cs)


func nearest_shop_in_range(pos: Vector2) -> int:
	for i in shops.size():
		if pos.distance_to(shops[i]["door"]) < 70.0:
			return i
	return -1


func shop_time(i: int) -> float:
	return 2.5 + float(shops[i]["value"]) / 1500.0


func in_fence(pos: Vector2) -> bool:
	return pos.distance_to(FENCE_POS) < SAFE_R


# ---------------------------------------------------------------- drawing

func _draw() -> void:
	var font := ThemeDB.fallback_font
	draw_rect(Rect2(Vector2.ZERO, WORLD), Color(0.16, 0.17, 0.2))
	for x in range(0, int(WORLD.x), 80):
		draw_line(Vector2(x, 800), Vector2(x + 40, 800), Color(1, 1, 1, 0.15), 3.0)
	for y in range(420, 1180, 80):
		draw_line(Vector2(1200, y), Vector2(1200, y + 40), Color(1, 1, 1, 0.15), 3.0)

	for r in buildings:
		draw_rect(r.grow(12.0), Color(0.27, 0.28, 0.32))
		draw_rect(r, Color(0.35, 0.36, 0.42))

	for i in shops.size():
		var s: Dictionary = shops[i]
		var r: Rect2 = s["rect"]
		var col: Color = s["color"]
		if shop_robbed[i]:
			col = col.darkened(0.65)
		draw_rect(r, col)
		var label: String = s["name"] + (" - CLOSED" if shop_robbed[i] else "")
		draw_string(font, Vector2(r.position.x, r.position.y + r.size.y / 2.0 + 10.0), label, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 28, Color(0.1, 0.1, 0.12))
		var door: Vector2 = s["door"]
		draw_rect(Rect2(door - Vector2(20, 7), Vector2(40, 14)), Color.GRAY if shop_robbed[i] else Color.YELLOW)

	draw_circle(FENCE_POS, SAFE_R, Color(0.2, 0.8, 0.3, 0.22))
	draw_arc(FENCE_POS, SAFE_R, 0.0, TAU, 48, Color(0.3, 1.0, 0.4, 0.8), 3.0)
	draw_string(font, FENCE_POS + Vector2(-100, -SAFE_R - 10.0), "FENCE - SELL LOOT / SAFE ZONE", HORIZONTAL_ALIGNMENT_CENTER, 200, 16, Color(0.6, 1.0, 0.7))

	var flash := int(Time.get_ticks_msec() / 200.0) % 2 == 0
	for q in police_pos:
		draw_circle(q, POLICE_R, Color(0.1, 0.2, 0.75))
		draw_circle(q + Vector2(0, -5), 5.0, Color.RED if flash else Color(0.3, 0.6, 1.0))
		draw_arc(q, POLICE_R, 0.0, TAU, 16, Color.WHITE, 2.0)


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
	hint_label.text = "WASD move  |  Shift sprint  |  E rob / sell  |  Esc menu"
	layer.add_child(hint_label)


func _prompt_text() -> String:
	if local_player == null:
		return ""
	var p = local_player
	if p.stunned > 0.0:
		return "BUSTED! You lost your loot..."
	var i := nearest_shop_in_range(p.global_position)
	if i >= 0:
		var nm: String = shops[i]["name"]
		if shop_robbed[i]:
			return "%s is empty - it restocks soon" % nm
		if p.rob_target == i:
			return "Robbing %s... %d%%" % [nm, int(100.0 * p.rob_progress / shop_time(i))]
		return "Hold E to rob %s (%.1fs, $%d)" % [nm, shop_time(i), shops[i]["value"]]
	if in_fence(p.global_position):
		if p.bag > 0:
			return "Press E to sell loot ($%d)" % p.bag
		return "Safe zone - police can't touch you here"
	return ""


func _update_hud(delta: float) -> void:
	var vp := get_viewport_rect().size
	if local_player:
		info_label.text = "CASH  $%d\nBAG   $%d\nWANTED  %s" % [
			local_player.cash, local_player.bag,
			"|".repeat(heat) + ".".repeat(MAX_HEAT - heat)]
		stamina_bar.value = local_player.stamina
	prompt_label.text = _prompt_text()
	prompt_label.position = Vector2((vp.x - 800.0) / 2.0, vp.y - 110.0)
	hint_label.position = Vector2(16, vp.y - 34.0)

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
	team_label.position = Vector2(vp.x - 536.0, vp.y - 150.0)


func _process(delta: float) -> void:
	queue_redraw()
	_update_hud(delta)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_to_menu()


func _to_menu() -> void:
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
		p.position = FENCE_POS + Vector2(randf_range(-60.0, 60.0), randf_range(30.0, 70.0))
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
	if p == null or p.global_position.distance_to(shops[i]["door"]) > 120.0:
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


@rpc("authority", "call_local", "reliable")
func give_loot(v: int) -> void:
	if local_player:
		local_player.add_loot(v)


@rpc("authority", "call_local", "reliable")
func set_shop_state(i: int, robbed: bool) -> void:
	shop_robbed[i] = robbed
	if multiplayer.is_server() and not robbed:
		shop_alarm[i] = false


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
	return base + Vector2(randf_range(-30.0, 30.0), randf_range(-30.0, 30.0))


func _blocked(p: Vector2) -> bool:
	if not Rect2(10, 10, WORLD.x - 20.0, WORLD.y - 20.0).has_point(p):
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
		var pp: Vector2 = players[id].global_position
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
		var pp: Vector2 = p.global_position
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

const WP_X := [80.0, 500.0, 1200.0, 1850.0, 2320.0]
const WP_Y := [445.0, 800.0, 1130.0]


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
