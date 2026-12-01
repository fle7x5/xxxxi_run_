extends Control
# Run Speed - main menu / lobby (UI built in code)

var name_edit: LineEdit
var ip_edit: LineEdit
var status_label: Label
var players_label: Label
var start_btn: Button
var host_btn: Button
var join_btn: Button
var solo_btn: Button
var public_btn: Button
var bots_spin: SpinBox


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.06, 0.09)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(460, 0)
	box.add_theme_constant_override("separation", 10)
	center.add_child(box)

	var title := Label.new()
	title.text = "RUN SPEED"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 64)
	title.add_theme_color_override("font_color", Color(1.0, 0.8, 0.2))
	box.add_child(title)

	var sub := Label.new()
	sub.text = "رن سبيد"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_font_size_override("font_size", 30)
	box.add_child(sub)

	name_edit = LineEdit.new()
	name_edit.placeholder_text = "Your name"
	name_edit.text = "Player%d" % randi_range(10, 99)
	box.add_child(name_edit)

	var bots_row := HBoxContainer.new()
	var bots_lbl := Label.new()
	bots_lbl.text = "Bots (computer players):"
	bots_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bots_row.add_child(bots_lbl)
	bots_spin = SpinBox.new()
	bots_spin.min_value = 0
	bots_spin.max_value = 8
	bots_spin.value = 3
	bots_row.add_child(bots_spin)
	box.add_child(bots_row)

	solo_btn = Button.new()
	solo_btn.text = "Play Solo"
	solo_btn.pressed.connect(_on_solo)
	box.add_child(solo_btn)

	host_btn = Button.new()
	host_btn.text = "Host Squad (friends join by your IP)"
	host_btn.pressed.connect(_on_host)
	box.add_child(host_btn)

	public_btn = Button.new()
	public_btn.text = "Join Public Server"
	public_btn.pressed.connect(_on_public)
	box.add_child(public_btn)

	ip_edit = LineEdit.new()
	ip_edit.placeholder_text = "Host IP address"
	ip_edit.text = "127.0.0.1"
	box.add_child(ip_edit)

	join_btn = Button.new()
	join_btn.text = "Join Squad"
	join_btn.pressed.connect(_on_join)
	box.add_child(join_btn)

	start_btn = Button.new()
	start_btn.text = "START HEIST"
	start_btn.visible = false
	start_btn.pressed.connect(Net.start_game)
	box.add_child(start_btn)

	players_label = Label.new()
	players_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(players_label)

	status_label = Label.new()
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	box.add_child(status_label)

	var quit := Button.new()
	quit.text = "Quit"
	quit.pressed.connect(get_tree().quit)
	box.add_child(quit)

	Net.players_changed.connect(_refresh)
	Net.connect_failed.connect(_on_failed)
	Net.server_lost.connect(_on_failed)
	_refresh()


func _player_name() -> String:
	var n := name_edit.text.strip_edges()
	return n if n != "" else "Player"


func _set_busy(busy: bool) -> void:
	solo_btn.disabled = busy
	host_btn.disabled = busy
	join_btn.disabled = busy
	public_btn.disabled = busy


func _on_solo() -> void:
	Net.bot_count = int(bots_spin.value)
	if Net.host_game(_player_name()):
		Net.start_game()
	else:
		status_label.text = "Could not start. Is another copy of the game already hosting?"


func _on_host() -> void:
	Net.bot_count = int(bots_spin.value)
	if Net.host_game(_player_name()):
		_set_busy(true)
		start_btn.visible = true
		status_label.text = "Hosting on UDP port 7777. Give your friends your IP, then press START HEIST."
	else:
		status_label.text = "Could not host. Port 7777 may be in use."


func _on_public() -> void:
	if Net.PUBLIC_SERVER == "YOUR_SERVER_IP":
		status_label.text = "No public server set yet (edit PUBLIC_SERVER in net.gd)."
		return
	if Net.join_game(_player_name(), Net.PUBLIC_SERVER):
		_set_busy(true)
		status_label.text = "Connecting to the public server..."


func _on_join() -> void:
	if Net.join_game(_player_name(), ip_edit.text.strip_edges()):
		_set_busy(true)
		status_label.text = "Connecting..."
	else:
		status_label.text = "Invalid address."


func _on_failed() -> void:
	_set_busy(false)
	start_btn.visible = false
	status_label.text = "Connection failed or lost."
	_refresh()


func _refresh() -> void:
	var lines := PackedStringArray()
	for id in Net.players:
		lines.append("- " + str(Net.players[id]) + (" (host)" if id == 1 else ""))
	if Net.players.is_empty():
		players_label.text = ""
	else:
		players_label.text = "Squad (%d)\n%s" % [Net.players.size(), "\n".join(lines)]
		if not multiplayer.is_server():
			status_label.text = "Connected. Waiting for the host to start..."
