extends CharacterBody3D
# Run Speed - 3D player. Humans are controlled by their own peer;
# bots (negative ids) are controlled by the server.

const WALK_SPEED := 7.0
const RUN_SPEED := 11.0
const MOUSE_SENS := 0.0025
const CAM_DIST := 6.0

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
var face := 0.0

# camera (human only)
var cam: Camera3D
var yaw := 0.0
var pitch := -0.3

# visuals
var model: Node3D
var body_mat: StandardMaterial3D
var bag_mesh: MeshInstance3D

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
	if is_bot:
		bot_wait = randf_range(2.0, 20.0)


func p2() -> Vector2:
	return Vector2(global_position.x, global_position.z)


func _ready() -> void:
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	collision_layer = 1
	collision_mask = 2
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.4
	cap.height = 1.8
	shape.shape = cap
	shape.position = Vector3(0.0, 0.9, 0.0)
	add_child(shape)
	if DisplayServer.get_name() == "headless":
		return
	_build_model()
	if is_multiplayer_authority() and not is_bot:
		cam = Camera3D.new()
		cam.top_level = true
		cam.fov = 70.0
		cam.far = 500.0
		add_child(cam)
		cam.make_current()
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _build_model() -> void:
	model = Node3D.new()
	add_child(model)

	body_mat = StandardMaterial3D.new()
	body_mat.albedo_color = color
	var body := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 0.4
	cm.height = 1.8
	body.mesh = cm
	body.material_override = body_mat
	body.position = Vector3(0.0, 0.9, 0.0)
	model.add_child(body)

	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.08, 0.08, 0.1)
	var visor := MeshInstance3D.new()
	var vm := BoxMesh.new()
	vm.size = Vector3(0.46, 0.18, 0.3)
	visor.mesh = vm
	visor.material_override = dark
	visor.position = Vector3(0.0, 1.45, -0.28)
	model.add_child(visor)

	var brown := StandardMaterial3D.new()
	brown.albedo_color = Color(0.45, 0.3, 0.12)
	bag_mesh = MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.5, 0.55, 0.25)
	bag_mesh.mesh = bm
	bag_mesh.material_override = brown
	bag_mesh.position = Vector3(0.0, 1.15, 0.38)
	bag_mesh.visible = false
	model.add_child(bag_mesh)

	var lb := Label3D.new()
	lb.text = pname
	lb.font_size = 48
	lb.pixel_size = 0.008
	lb.outline_size = 12
	lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lb.position = Vector3(0.0, 2.4, 0.0)
	add_child(lb)


func _k(key: Key) -> bool:
	return Input.is_physical_key_pressed(key)


func _unhandled_input(event: InputEvent) -> void:
	if cam == null:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw -= event.relative.x * MOUSE_SENS
		pitch = clampf(pitch - event.relative.y * MOUSE_SENS, -1.2, 0.15)
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _move(dir: Vector3, want_run: bool, delta: float) -> void:
	var running := want_run and dir != Vector3.ZERO and not exhausted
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
	global_position.y = 0.0
	if dir != Vector3.ZERO:
		face = lerp_angle(face, atan2(-dir.x, -dir.z), minf(1.0, 14.0 * delta))
		if model:
			model.rotation.y = face


func _update_camera() -> void:
	if cam == null:
		return
	var target := global_position + Vector3(0.0, 1.6, 0.0)
	var offset := Basis.from_euler(Vector3(pitch, yaw, 0.0)) * Vector3(0.0, 0.0, CAM_DIST)
	var desired := target + offset
	var q := PhysicsRayQueryParameters3D.create(target, desired, 2)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		desired = hit["position"] + (target - desired).normalized() * 0.3
	cam.global_position = desired
	cam.look_at(target, Vector3.UP)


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
		velocity = Vector3.ZERO
		_update_camera()
		_send()
		return

	var inp := Vector2(
		float(_k(KEY_D) or _k(KEY_RIGHT)) - float(_k(KEY_A) or _k(KEY_LEFT)),
		float(_k(KEY_S) or _k(KEY_DOWN)) - float(_k(KEY_W) or _k(KEY_UP)))
	var fwd := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var dir := right * inp.x + fwd * (-inp.y)

	_move(dir, _k(KEY_SHIFT), delta)
	_interact(delta)
	_update_camera()
	_send()


func _interact(delta: float) -> void:
	if not _k(KEY_E) or lock > 0.0:
		rob_target = -1
		rob_progress = 0.0
		return

	var target: int = game.nearest_shop_in_range(p2())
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
	elif target < 0 and game.in_fence(p2()) and bag > 0:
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
		velocity = Vector3.ZERO
		bot_state = "idle"
		bot_path.clear()
		bot_wait = 1.0
		rob_target = -1
		rob_progress = 0.0
		_send()
		return

	var threat: float = game.nearest_police_dist(p2())
	var safe: bool = game.in_fence(p2())
	if not safe and threat < 15.0 and bot_state != "to_fence":
		_bot_go_fence()
	var want_run := threat < 19.0 and not safe

	match bot_state:
		"idle":
			velocity = Vector3.ZERO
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
			velocity = Vector3.ZERO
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
	if heat >= 3 or threat < 20.0 or avail.is_empty():
		bot_wait = 2.0
		if not safe:
			_bot_go_fence()
		return
	var best := -1
	var best_score := -1.0
	for i in avail:
		var d := p2().distance_to(game.shops[i]["door"])
		var score: float = (float(game.shops[i]["value"]) / (d + 25.0)) * randf_range(0.6, 1.4)
		if score > best_score:
			best_score = score
			best = i
	bot_goal = game.shops[best]["door"]
	bot_path = game.find_path(p2(), bot_goal)
	bot_state = "to_shop"
	bot_stuck_pos = p2()
	bot_stuck_t = 0.0


func _bot_go_fence() -> void:
	rob_target = -1
	rob_progress = 0.0
	bot_goal = game.FENCE_POS
	if game.in_fence(p2()):
		bot_state = "idle"
		bot_wait = 0.5
		return
	bot_path = game.find_path(p2(), bot_goal)
	bot_state = "to_fence"
	bot_stuck_pos = p2()
	bot_stuck_t = 0.0


func _bot_follow(want_run: bool, delta: float) -> void:
	if bot_path.is_empty():
		velocity = Vector3.ZERO
		return
	var tgt: Vector2 = bot_path[0]
	if p2().distance_to(tgt) < 1.2:
		bot_path.remove_at(0)
		velocity = Vector3.ZERO
		return
	var d2 := (tgt - p2()).normalized()
	_move(Vector3(d2.x, 0.0, d2.y), want_run, delta)
	bot_stuck_t += delta
	if bot_stuck_t >= 1.2:
		if p2().distance_to(bot_stuck_pos) < 0.6:
			bot_path = game.find_path(p2(), bot_goal)
		bot_stuck_pos = p2()
		bot_stuck_t = 0.0


func _bot_arrived() -> void:
	if bot_state == "to_shop":
		var i: int = game.nearest_shop_in_range(p2())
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
	global_position = Vector3(game.FENCE_POS.x + randf_range(-3.0, 3.0), 0.0, game.FENCE_POS.y + randf_range(2.5, 4.5))
	sync_stats.rpc(cash, bag)
	_send()


func _send() -> void:
	update_pos.rpc(global_position, face)


@rpc("authority", "call_remote", "unreliable_ordered")
func update_pos(p: Vector3, f: float) -> void:
	global_position = p
	face = f
	if model:
		model.rotation.y = f


@rpc("authority", "call_remote", "reliable")
func sync_stats(c: int, b: int) -> void:
	cash = c
	bag = b


func _process(_delta: float) -> void:
	if model == null:
		return
	bag_mesh.visible = bag > 0
	var c := color
	if stunned > 0.0 and int(Time.get_ticks_msec() / 120.0) % 2 == 0:
		c = c.darkened(0.6)
	body_mat.albedo_color = c
