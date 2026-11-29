extends CharacterBody2D
# Run Speed - player. Humans are controlled by their own peer;
# bots (negative ids) are controlled by the server.

const WALK_SPEED := 230.0
const RUN_SPEED := 360.0

var game
var peer_id := 1
var pname := ""
var color := Color.WHITE
var stamina := 100.0
var exhausted := false
var cash := 0
var bag := 0
var stunned := 0.0
var rob_target := -1
var rob_progress := 0.0
var lock := 0.0

# --- bot AI (runs only on the server) ---
var is_bot := false
var bot_state := "idle"
var bot_path: Array = []
var bot_goal := Vector2.ZERO
var bot_wait := 1.0
var bot_stuck_t := 0.0
var bot_stuck_pos := Vector2.ZERO


func setup(id: int, n: String, c: Color) -> void:
	peer_id = id
	pname = n
	color = c
	is_bot = id < 0
	name = str(id)
	set_multiplayer_authority(1 if is_bot else id)


func _ready() -> void:
	collision_layer = 1
	collision_mask = 2
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 12.0
	shape.shape = circle
	add_child(shape)
	if is_multiplayer_authority() and not is_bot:
		var cam := Camera2D.new()
		cam.position_smoothing_enabled = true
		cam.limit_left = 0
		cam.limit_top = 0
		cam.limit_right = int(game.WORLD.x)
		cam.limit_bottom = int(game.WORLD.y)
		add_child(cam)


func _k(key: Key) -> bool:
	return Input.is_physical_key_pressed(key)


func _move(dir: Vector2, want_run: bool, delta: float) -> void:
	var running := want_run and dir != Vector2.ZERO and not exhausted
	if running:
		stamina = maxf(0.0, stamina - 40.0 * delta)
		if stamina <= 0.0:
			exhausted = true
	else:
		stamina = minf(100.0, stamina + 20.0 * delta)
		if exhausted and stamina >= 30.0:
			exhausted = false
	velocity = dir.normalized() * (RUN_SPEED if running else WALK_SPEED)
	move_and_slide()


func _physics_process(delta: float) -> void:
	if not is_multiplayer_authority():
		return
	if is_bot:
		_bot_physics(delta)
		return

	if lock > 0.0:
		lock -= delta
	if stunned > 0.0:
		stunned -= delta
		velocity = Vector2.ZERO
		_send()
		return

	var dir := Vector2.ZERO
	if _k(KEY_W) or _k(KEY_UP):
		dir.y -= 1.0
	if _k(KEY_S) or _k(KEY_DOWN):
		dir.y += 1.0
	if _k(KEY_A) or _k(KEY_LEFT):
		dir.x -= 1.0
	if _k(KEY_D) or _k(KEY_RIGHT):
		dir.x += 1.0

	_move(dir, _k(KEY_SHIFT), delta)
	_interact(delta)
	_send()


func _interact(delta: float) -> void:
	if not _k(KEY_E) or lock > 0.0:
		rob_target = -1
		rob_progress = 0.0
		return

	var target: int = game.nearest_shop_in_range(global_position)
	if target >= 0 and not game.shop_robbed[target]:
		if rob_target != target:
			rob_target = target
			rob_progress = 0.0
			game.request_start_rob.rpc_id(1, target)
		rob_progress += delta
		if rob_progress >= game.shop_time(target):
			game.request_finish_rob.rpc_id(1, target)
			rob_target = -1
			rob_progress = 0.0
			lock = 0.8
	elif target < 0 and game.in_fence(global_position) and bag > 0:
		cash += bag
		bag = 0
		sync_stats.rpc(cash, bag)
		rob_target = -1
		rob_progress = 0.0
	else:
		rob_target = -1
		rob_progress = 0.0


# ---------------------------------------------------------------- bots

func _bot_physics(delta: float) -> void:
	if stunned > 0.0:
		stunned -= delta
		velocity = Vector2.ZERO
		bot_state = "idle"
		bot_path.clear()
		bot_wait = 1.0
		rob_target = -1
		rob_progress = 0.0
		_send()
		return

	var threat: float = game.nearest_police_dist(global_position)
	var safe: bool = game.in_fence(global_position)
	if not safe and threat < 240.0 and bot_state != "to_fence":
		_bot_go_fence()
	var want_run := threat < 300.0 and not safe

	match bot_state:
		"idle":
			velocity = Vector2.ZERO
			bot_wait -= delta
			if safe and bag > 0:
				cash += bag
				bag = 0
				sync_stats.rpc(cash, bag)
				bot_wait = randf_range(1.0, 3.0)
			elif bot_wait <= 0.0:
				_bot_decide(threat, safe)
		"to_shop", "to_fence":
			_bot_follow(want_run, delta)
			if bot_path.is_empty():
				_bot_arrived()
		"rob":
			velocity = Vector2.ZERO
			rob_progress += delta
			if game.shop_robbed[rob_target]:
				rob_target = -1
				rob_progress = 0.0
				bot_state = "idle"
				bot_wait = 0.3
			elif rob_progress >= game.shop_time(rob_target):
				game._server_finish_rob(peer_id, rob_target)
				rob_target = -1
				rob_progress = 0.0
				bot_state = "idle"
				bot_wait = 0.6
	_send()


func _bot_decide(threat: float, safe: bool) -> void:
	var avail: Array = game.available_shops()
	var heat: int = game.heat
	if bag > 0 and (bag >= 4000 or heat >= 3 or avail.is_empty() or randf() < 0.35):
		_bot_go_fence()
		return
	if heat >= 4 or threat < 320.0 or avail.is_empty():
		bot_wait = 2.0
		if not safe:
			_bot_go_fence()
		return
	var best := -1
	var best_score := -1.0
	for i in avail:
		var d := global_position.distance_to(game.shops[i]["door"])
		var score: float = (float(game.shops[i]["value"]) / (d + 400.0)) * randf_range(0.6, 1.4)
		if score > best_score:
			best_score = score
			best = i
	bot_goal = game.shops[best]["door"]
	bot_path = game.find_path(global_position, bot_goal)
	bot_state = "to_shop"
	bot_stuck_pos = global_position
	bot_stuck_t = 0.0


func _bot_go_fence() -> void:
	rob_target = -1
	rob_progress = 0.0
	bot_goal = game.FENCE_POS
	if game.in_fence(global_position):
		bot_state = "idle"
		bot_wait = 0.5
		return
	bot_path = game.find_path(global_position, bot_goal)
	bot_state = "to_fence"
	bot_stuck_pos = global_position
	bot_stuck_t = 0.0


func _bot_follow(want_run: bool, delta: float) -> void:
	if bot_path.is_empty():
		velocity = Vector2.ZERO
		return
	var tgt: Vector2 = bot_path[0]
	if global_position.distance_to(tgt) < 18.0:
		bot_path.remove_at(0)
		velocity = Vector2.ZERO
		return
	_move((tgt - global_position).normalized(), want_run, delta)
	bot_stuck_t += delta
	if bot_stuck_t >= 1.2:
		if global_position.distance_to(bot_stuck_pos) < 10.0:
			bot_path = game.find_path(global_position, bot_goal)
		bot_stuck_pos = global_position
		bot_stuck_t = 0.0


func _bot_arrived() -> void:
	if bot_state == "to_shop":
		var i: int = game.nearest_shop_in_range(global_position)
		if i >= 0 and not game.shop_robbed[i]:
			bot_state = "rob"
			rob_target = i
			rob_progress = 0.0
			game._server_start_rob(i)
			return
	bot_state = "idle"
	bot_wait = 0.5


# ---------------------------------------------------------------- common

func add_loot(v: int) -> void:
	bag += v
	sync_stats.rpc(cash, bag)


func on_arrested() -> void:
	bag = 0
	stunned = 3.0
	rob_target = -1
	rob_progress = 0.0
	global_position = game.FENCE_POS + Vector2(randf_range(-50.0, 50.0), randf_range(40.0, 70.0))
	sync_stats.rpc(cash, bag)
	_send()


func _send() -> void:
	update_pos.rpc(global_position)


@rpc("authority", "call_remote", "unreliable_ordered")
func update_pos(p: Vector2) -> void:
	global_position = p


@rpc("authority", "call_remote", "reliable")
func sync_stats(c: int, b: int) -> void:
	cash = c
	bag = b


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	var c := color
	if stunned > 0.0 and int(Time.get_ticks_msec() / 120.0) % 2 == 0:
		c = c.darkened(0.6)
	draw_circle(Vector2(0, 3), 14.0, Color(0, 0, 0, 0.35))
	draw_circle(Vector2.ZERO, 12.0, c)
	draw_arc(Vector2.ZERO, 12.0, 0.0, TAU, 24, Color.WHITE, 2.0)
	if bag > 0:
		draw_rect(Rect2(-7, -3, 14, 11), Color(0.45, 0.3, 0.12))
	var font := ThemeDB.fallback_font
	draw_string(font, Vector2(-60, -22), pname, HORIZONTAL_ALIGNMENT_CENTER, 120, 16, Color.WHITE)
	if rob_target >= 0 and rob_progress > 0.0:
		var frac := clampf(rob_progress / game.shop_time(rob_target), 0.0, 1.0)
		draw_arc(Vector2.ZERO, 22.0, -PI / 2.0, -PI / 2.0 + TAU * frac, 32, Color.YELLOW, 4.0)
