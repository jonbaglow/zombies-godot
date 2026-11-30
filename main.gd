extends Node3D
# Last Stand at Number 37, Godot edition.
# A port of the three.js zombie game. Plan coordinates (pixels on the floor plan) are
# converted to metres with the same helpers as the web version, so positions match.

const S := 0.0156
const FL := 2.65
const EYE := 1.65
const R := 0.2
const STEP := 0.3
const VM_LAYER := 1 << 19
const SR := 22050

func X(px: float) -> float: return (px - 505.0) * S
func Z(py: float) -> float: return (py - 1460.0) * S
func U(fx: float) -> float: return 335.0 + (fx - 357.0) * 1.066
func V(fy: float) -> float: return 1030.0 + (fy - 1050.0) * 1.066
func A(x: float, z: float) -> Vector3: return Vector3(X(x), 0.0, Z(z))

# ---------- weapons ----------
const W := {
	"pistol": {"n": "Pistol", "dmg": 60.0, "rate": 0.28, "mag": 8, "res": 80, "rl": 1.6},
	"smg": {"n": "SMG", "dmg": 45.0, "rate": 0.085, "auto": true, "mag": 30, "res": 150, "rl": 2.2},
	"rifle": {"n": "Rifle", "dmg": 130.0, "rate": 0.17, "mag": 20, "res": 140, "rl": 2.0},
	"shotgun": {"n": "Shotgun", "dmg": 45.0, "pel": 8, "spread": 0.085, "rate": 0.85, "mag": 6, "res": 42, "rl": 2.8},
	"lmg": {"n": "LMG", "dmg": 85.0, "rate": 0.1, "auto": true, "mag": 75, "res": 300, "rl": 4.0},
	"blaster": {"n": "Wonder Blaster", "dmg": 1100.0, "rate": 0.4, "mag": 20, "res": 160, "rl": 2.5, "splash": 2.6},
}
const REAR := {"pistol": 0.07, "smg": 0.27, "rifle": 0.38, "shotgun": 0.39, "lmg": 0.38, "blaster": 0.08}
const KICK := {"pistol": 0.03, "smg": 0.02, "rifle": 0.04, "shotgun": 0.08, "lmg": 0.03, "blaster": 0.05}

func mk(k: String) -> Dictionary: return {"k": k, "up": false, "mag": W[k].mag, "res": W[k].res}
func st(g: Dictionary) -> Dictionary:
	var b: Dictionary = W[g.k].duplicate()
	if g.up:
		b.n = b.n + " Mk II"; b.dmg = b.dmg * 2.2
		b.mag = int(round(b.mag * 1.5)); b.res = int(round(b.res * 1.6))
	return b

# ---------- state ----------
var gs := {}
func fresh() -> Dictionary:
	return {"pts": 500, "round": 0, "hp": 100.0, "maxhp": 100.0, "hurtT": 0.0, "guns": [mk("pistol")], "cur": 0,
		"fireT": 0.0, "rlT": 0.0, "trig": false, "use": false, "useHeld": false, "tough": false, "quick": false,
		"alive": true, "toSpawn": 0, "spawnT": 0.0, "breakT": 0.0, "kills": 0, "insta": 0.0, "dbl": 0.0,
		"drops": 0, "started": false, "knifeT": 0.0}

# player
var pos := Vector3()
var feet := 0.0
var yaw := PI
var pitch := 0.0
var cam: Camera3D
var space: PhysicsDirectSpaceState3D
var touch := false

# ---------- helpers ----------
func M(c: String, metal := 0.0, rough := 0.8, emis := "", ei := 1.0, alpha := 1.0, unshaded := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(c)
	m.metallic = metal
	m.roughness = rough
	if emis != "":
		m.emission_enabled = true
		m.emission = Color(emis)
		m.emission_energy_multiplier = ei
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color.a = alpha
	if unshaded:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return m

func ray(from: Vector3, to: Vector3, mask := 1) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, mask)
	q.hit_back_faces = true
	return space.intersect_ray(q)

func box_mesh(w: float, h: float, d: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(w, h, d)
	mi.mesh = bm
	mi.material_override = mat
	return mi

# A solid box in the level (part of the walkable / shootable world).
func solid_box(w: float, h: float, d: float, mat: Material, p: Vector3) -> StaticBody3D:
	var sb := StaticBody3D.new()
	sb.collision_layer = 1
	sb.collision_mask = 0
	sb.position = p
	sb.add_child(box_mesh(w, h, d, mat))
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(w, h, d)
	cs.shape = bs
	sb.add_child(cs)
	add_child(sb)
	return sb

func show_solid(b: StaticBody3D, on: bool) -> void:
	b.visible = on
	b.collision_layer = 1 if on else 0

# ================= SETUP =================
var lamps: Array = []
var flick: OmniLight3D
var sun: DirectionalLight3D

func _ready() -> void:
	randomize()
	gs = fresh()
	touch = DisplayServer.is_touchscreen_available()
	setup_input()
	setup_world()
	load_house()
	build_level_objects()
	build_nav()
	setup_viewmodel()
	setup_audio()
	setup_hud()
	if is_auto():
		call_deferred("start_game")
	if OS.has_feature("web") and str(JavaScriptBridge.eval("location.hash")).begins_with("#show"):
		call_deferred("showcase", str(JavaScriptBridge.eval("location.hash")))
	if "--ceil" in OS.get_cmdline_user_args():
		call_deferred("ceilprobe")
	if "--floormap" in OS.get_cmdline_user_args():
		call_deferred("floormap")
	if "--scenario" in OS.get_cmdline_user_args():
		call_deferred("run_scenario")

func setup_input() -> void:
	var keys := {"move_f": [KEY_W, KEY_UP], "move_b": [KEY_S, KEY_DOWN], "move_l": [KEY_A, KEY_LEFT], "move_r": [KEY_D, KEY_RIGHT],
		"sprint": [KEY_SHIFT], "fire_key": [KEY_SPACE, KEY_F], "reload": [KEY_R], "use": [KEY_E], "swap": [KEY_Q, KEY_1, KEY_2], "knife": [KEY_V]}
	for a in keys:
		if not InputMap.has_action(a):
			InputMap.add_action(a)
		for k in keys[a]:
			var ev := InputEventKey.new()
			ev.physical_keycode = k
			InputMap.action_add_event(a, ev)

func setup_world() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color("#0d1226")
	sm.sky_horizon_color = Color("#5a3a4e")
	sm.sky_curve = 0.12
	sm.ground_bottom_color = Color("#07080c")
	sm.ground_horizon_color = Color("#2a1e28")
	sm.sun_angle_max = 0.0
	sky.sky_material = sm
	env.sky = sky
	env.glow_enabled = true
	env.glow_intensity = 0.7
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 0.9
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.ambient_light_color = Color("#8c8a96")
	env.ambient_light_energy = 0.42
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color("#1a1824")
	env.fog_density = 0.035
	we.environment = env
	add_child(we)
	if OS.has_feature("web"):
		var hh := str(JavaScriptBridge.eval("location.hash"))
		if "nofog" in hh: env.fog_enabled = false
		if "noglow" in hh: env.glow_enabled = false
		if "nosky" in hh: env.background_mode = Environment.BG_COLOR; env.background_color = Color("#ff00ff")
		if "noamb" in hh: env.ambient_light_energy = 0.0
	sun = DirectionalLight3D.new()
	sun.light_color = Color("#9fb3ff")
	sun.light_energy = 0.45
	sun.rotation = Vector3(deg_to_rad(-52), deg_to_rad(35), 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 40.0
	sun.light_cull_mask = 0xFFFFF & ~VM_LAYER
	add_child(sun)
	var spots := [[450, 1200, 2.3], [600, 1150, 2.3], [560, 1590, 2.3], [550, 1820, 2.3], [420, 1660, 2.3], [420, 1560, FL + 2.1], [520, 1650, FL + 2.1], [480, 1220, FL + 2.0]]
	for i in spots.size():
		var l := OmniLight3D.new()
		l.light_color = Color("#ffcf8a") if i == 2 else Color("#ffd9a0")
		l.light_energy = 1.3
		l.omni_range = 8.0
		l.omni_attenuation = 1.2
		l.shadow_enabled = i in [0, 2, 3, 4]
		l.shadow_bias = 0.05
		l.position = Vector3(X(spots[i][0]), spots[i][2], Z(spots[i][1]))
		l.light_cull_mask = 0xFFFFF & ~VM_LAYER
		add_child(l)
		lamps.append(l)
	flick = lamps[4]
	cam = Camera3D.new()
	cam.near = 0.05
	cam.far = 120.0
	cam.cull_mask = 0xFFFFF & ~VM_LAYER
	cam.rotation_order = EULER_ORDER_YXZ
	add_child(cam)
	cam.current = true

func load_house() -> void:
	var house: Node3D = load("res://assets/house.glb").instantiate()
	add_child(house)
	var fixed := {}
	for mi in house.find_children("*", "MeshInstance3D", true, false):
		# the model was built with some one-sided faces (ceilings seen from below); show both sides
		for si in mi.mesh.get_surface_count():
			var mt = mi.mesh.surface_get_material(si)
			if mt is BaseMaterial3D and not fixed.has(mt):
				mt.cull_mode = BaseMaterial3D.CULL_DISABLED
				fixed[mt] = true
		if String(mi.name).begins_with("C_"):
			var sb := StaticBody3D.new()
			sb.collision_layer = 1
			sb.collision_mask = 0
			var cs := CollisionShape3D.new()
			var sh: ConcavePolygonShape3D = mi.mesh.create_trimesh_shape()
			sh.backface_collision = true
			cs.shape = sh
			sb.add_child(cs)
			mi.add_child(sb)

# ---------- level objects for the game ----------
const WOOD := ["#8a6440", "#7a5636", "#9b7148", "#6e4c2f"]
const YS := [0.22, 0.5, 0.8, 1.05, 1.3, 1.75]
var bars: Array = []
var debris: Array = []
var stairs_open := false
var crate_lid: MeshInstance3D
var crate_gun: Node3D
var crate_shown := ""
var crate_state := "idle"
var crate_t := 0.0
var crate_k := ""

func boards(cx: float, cz: float, w: float, ys: Array) -> Array:
	var out := []
	for i in ys.size():
		var b := solid_box(w, 0.16, 0.05, M(WOOD[i % 4], 0.0, 0.85), Vector3(cx, ys[i], cz))
		b.rotation.z = (randf() - 0.5) * 0.24
		out.append(b)
	return out

func build_level_objects() -> void:
	var fr_ys := []
	for y in YS: fr_ys.append(y - 0.36)
	bars = [
		{"name": "front door", "side": -1, "lim": Z(1925) - 0.6, "pos": A(378, 1925), "b": boards(X(378), Z(1925), 1.0, YS), "from": "path", "to": "fd_in"},
		{"name": "bay window", "side": -1, "lim": Z(1993) - 0.6, "pos": A(545, 1990), "b": boards(X(545), Z(1993), 1.45, [0.95, 1.2, 1.45, 1.7, 1.95, 2.15]), "from": "fg_r", "to": "bay_in"},
		{"name": "French doors", "side": 1, "lim": Z(1049) + 0.6, "pos": A(462, 1050), "b": boards(X(462), Z(1049), 2.0, fr_ys), "from": "fr_out", "to": "fr_in"},
	]
	for b in bars:
		b.n = b.b.size(); b.tearT = 0.0; b.repT = 0.0
	# stair debris
	var dc := ["#6b5a48", "#5b4a3a", "#7d6a55", "#4b4038", "#8a7a66"]
	for i in 9:
		var d := solid_box(0.35 + randf() * 0.25, 0.3 + randf() * 0.4, 0.3 + randf() * 0.4, M(dc[i % 5]),
			Vector3(X(372) - 0.05 + (randf() - 0.5) * 0.2, 0.2 + floor(i / 3.0) * 0.45, Z(1658) + (randf() - 0.5) * 0.4))
		d.rotation = Vector3(randf() * 0.4, randf() * 3.0, randf() * 0.4)
		debris.append(d)
	var plank := solid_box(1.0, 0.08, 0.18, M("#8a6440"), Vector3(X(372), 1.1, Z(1650)))
	plank.rotation.z = 0.7
	debris.append(plank)
	var door := solid_box(0.82, 1.7, 0.05, M("#5b4a3a"), Vector3(X(372), 0.85, Z(1643)))
	door.rotation.x = -0.12
	debris.append(door)
	# perk machines and the upgrade station
	machine(615, 1290, 652, 1330, "#7a1d1d", "#ff5a3c", -0.36, "TOUGH BREW")
	machine(459, 1616, 489, 1653, "#1d5a3a", "#4dff9a", FL, "QUICK HANDS")
	machine(474, 1871, 531, 1909, "#24263a", "#8f6bff", FL, "UPGRADE")
	# mystery crate
	var crate := solid_box(0.95, 0.42, 0.42, M("#3d2a1a", 0.0, 0.7), Vector3(X(651), 1.02, Z(1590)))
	crate.rotation.y = PI / 2
	crate_lid = box_mesh(0.97, 0.06, 0.44, M("#2b1d12"))
	crate_lid.position = Vector3(X(651), 1.26, Z(1590))
	crate_lid.rotation.y = PI / 2
	add_child(crate_lid)
	var cg := OmniLight3D.new()
	cg.light_color = Color("#7fb8ff"); cg.light_energy = 0.9; cg.omni_range = 3.0
	cg.position = Vector3(X(640), 1.6, Z(1590))
	add_child(cg)
	crate_gun = Node3D.new()
	crate_gun.position = Vector3(X(646), 1.45, Z(1590))
	crate_gun.rotation.y = PI / 2
	crate_gun.visible = false
	add_child(crate_gun)
	# chalk outlines for wall buys
	chalk(Vector3(X(372), 1.1, Z(1457) - 0.01), PI, "SMG 1000")
	chalk(Vector3(X(459) + 0.01, 1.35, Z(1600)), PI / 2, "RIFLE 1200")
	chalk(Vector3(X(U(400)), FL + 1.35, Z(V(1745)) - 0.01), PI, "SHOTGUN 1500")

func machine(x1: float, z1: float, x2: float, z2: float, body: String, glow: String, y0: float, label: String) -> void:
	var w := (x2 - x1) * S
	var d := (z2 - z1) * S
	var c := Vector3(X((x1 + x2) / 2), y0, Z((z1 + z2) / 2))
	solid_box(w, 1.75, d, M(body, 0.2, 0.5), c + Vector3(0, 0.875, 0))
	var top := box_mesh(w * 0.9, 0.18, d * 0.9, M(glow, 0.0, 0.5, glow, 2.0))
	top.position = c + Vector3(0, 1.84, 0)
	add_child(top)
	var gl := OmniLight3D.new()
	gl.light_color = Color(glow); gl.light_energy = 0.8; gl.omni_range = 2.5
	gl.position = c + Vector3(0, 2.0, 0)
	add_child(gl)
	var lb := Label3D.new()
	lb.text = label
	lb.font_size = 48
	lb.pixel_size = 0.004
	lb.outline_size = 8
	lb.modulate = Color(glow)
	lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lb.position = c + Vector3(0, 2.15, 0)
	add_child(lb)

func chalk(p: Vector3, ry: float, txt: String) -> void:
	var lb := Label3D.new()
	lb.text = txt
	lb.font_size = 48
	lb.pixel_size = 0.0032
	lb.outline_size = 0
	lb.modulate = Color(0.94, 0.94, 0.9, 0.9)
	lb.position = p
	lb.rotation.y = ry
	lb.double_sided = false
	add_child(lb)

# ---------- navigation graph ----------
var N := {}
var dist := {}
const NODES := [["s1", 300, 2230, 0], ["s2", 650, 2230, 0], ["st", 378, 2150, 0], ["gate", 378, 2063, 0], ["path", 378, 1985, 0], ["fd_in", 378, 1905, 0], ["fg_r", 545, 2030, 0], ["bay_in", 555, 1905, 0],
	["g_sp", 480, 470, -1], ["g_sp2", 420, 650, -1], ["g_door", 620, 712, -1], ["st_bot", 616, 762, 2], ["st_top", 616, 842, 0], ["y_sp", 400, 870, 0], ["yard", 470, 950, 0], ["fr_out", 462, 1005, 0], ["fr_in", 462, 1080, 0],
	["k_a", 425, 1082, 0], ["k_b", 425, 1300, 0], ["e_top", 540, 1072, 0], ["e_r", 545, 1300, 0], ["lobby", 425, 1420, 0], ["dr_gap", 593, 1450, 0], ["dr_in", 593, 1500, 0], ["dr_e", 628, 1560, 0], ["dr_s", 600, 1688, 0],
	["h_top", 424, 1500, 0], ["h_a", 424, 1650, 0], ["h_b", 400, 1712, 0], ["h_mid", 405, 1748, 0], ["h_front", 390, 1850, 0], ["lv_door", 452, 1748, 0], ["lv", 530, 1752, 0], ["lv_r", 610, 1820, 0],
	["st_b", 372, 1665, 0], ["st_t", 378, 1452, 1], ["u_x", 420, 1478, 1], ["u_hall", 420, 1600, 1], ["u_s", 420, 1722, 1],
	["ext_gap", 397, 1440, 1], ["ext_land", 391, 1382, 1], ["b2_door", 395, 1299, 1], ["b2", 400, 1232, 1], ["bath_door", 433, 1348, 1], ["bath", 470, 1362, 1],
	["b1_door", 452, 1674, 1], ["b1", 505, 1665, 1], ["off_door", 438, 1768, 1], ["off", 420, 1830, 1], ["m_door", 466, 1748, 1], ["m", 505, 1800, 1]]
const EDGES := [["s1", "st"], ["s2", "st"], ["st", "gate"], ["gate", "path"], ["gate", "fg_r"], ["path", "fd_in"], ["fg_r", "bay_in"],
	["g_sp", "g_door"], ["g_sp2", "g_door"], ["g_door", "st_bot"], ["st_bot", "st_top"], ["st_top", "yard"], ["y_sp", "yard"], ["yard", "fr_out"], ["fr_out", "fr_in"],
	["fr_in", "k_a"], ["fr_in", "e_top"], ["k_a", "k_b"], ["e_top", "e_r"], ["e_r", "k_b"], ["k_b", "lobby"], ["e_r", "dr_gap"], ["dr_gap", "dr_in"], ["dr_in", "dr_e"], ["dr_e", "dr_s"], ["dr_s", "lv"],
	["lobby", "h_top"], ["h_top", "h_a"], ["h_a", "h_b"], ["h_b", "h_mid"], ["h_mid", "h_front"], ["h_front", "fd_in"], ["h_mid", "lv_door"], ["lv_door", "lv"], ["lv", "lv_r"], ["lv_r", "bay_in"],
	["h_b", "st_b"], ["st_b", "st_t"], ["st_t", "u_x"], ["st_t", "ext_gap"], ["u_x", "u_hall"], ["u_hall", "u_s"], ["u_x", "ext_gap"], ["ext_gap", "ext_land"], ["ext_land", "b2_door"], ["b2_door", "b2"],
	["ext_land", "bath_door"], ["bath_door", "bath"], ["u_hall", "b1_door"], ["b1_door", "b1"], ["u_s", "off_door"], ["off_door", "off"], ["u_s", "m_door"], ["m_door", "m"]]
const INS := ["fd_in", "bay_in", "fr_in"]

func build_nav() -> void:
	for a in NODES:
		var y := 0.0
		match int(a[3]):
			1: y = FL
			-1: y = -2.0
			2: y = -1.8
		N[a[0]] = {"id": a[0], "p": Vector3(X(a[1]), y, Z(a[2])), "nb": []}
	for e in EDGES:
		N[e[0]].nb.append(e[1])
		N[e[1]].nb.append(e[0])

func edge_open(a: String, b: String) -> bool:
	return stairs_open or not ((a == "st_b" and b == "st_t") or (a == "st_t" and b == "st_b"))

func nearest_node(p: Vector3, y: float) -> String:
	var best := ""
	var bd := 1e9
	for id in N:
		var n: Dictionary = N[id]
		if abs(n.p.y - y) > 1.3: continue
		var d: float = pow(n.p.x - p.x, 2) + pow(n.p.z - p.z, 2)
		if d < bd:
			bd = d; best = id
	return best

func bfs() -> void:
	var s := nearest_node(pos, feet)
	dist = {}
	if s == "": return
	var q := [s]
	dist[s] = 0.0
	while q.size() > 0:
		var a: String = q.pop_front()
		for b in N[a].nb:
			if not dist.has(b) and edge_open(a, b):
				dist[b] = dist[a] + N[a].p.distance_to(N[b].p)
				q.append(b)

# ---------- viewmodel ----------
var vm_vp: SubViewport
var vm_cam: Camera3D
var vm: Node3D
var gun_m: Node3D
var flash: OmniLight3D
var world_flash: OmniLight3D
var flash_s: MeshInstance3D
var VB := Vector3(0.15, -0.15, -0.3)
var kick := 0.0
var bob := 0.0
var shake := 0.0
var sway := Vector2()
var last_yaw := 0.0
var last_pitch := 0.0
var step_d := 0.0
var last_p := Vector3()
var GM := {}

func setup_viewmodel() -> void:
	var cont := SubViewportContainer.new()
	cont.stretch = true
	cont.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cont.set_anchors_preset(Control.PRESET_FULL_RECT)
	var layer := CanvasLayer.new()
	layer.layer = 1
	add_child(layer)
	layer.add_child(cont)
	vm_vp = SubViewport.new()
	vm_vp.transparent_bg = true
	vm_vp.own_world_3d = true
	vm_vp.handle_input_locally = false
	vm_vp.msaa_3d = Viewport.MSAA_2X
	cont.add_child(vm_vp)
	vm_cam = Camera3D.new()
	vm_cam.near = 0.01
	vm_cam.far = 10.0
	vm_cam.cull_mask = VM_LAYER
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#a8b0c8")
	env.ambient_light_energy = 0.3
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	vm_cam.environment = env
	vm_vp.add_child(vm_cam)
	vm_cam.current = true
	for dl in [[Color("#fff1dc"), 0.8, Vector3(-0.7, 0.5, 0)], [Color("#9fb3ff"), 0.45, Vector3(0.2, 2.2, 0)]]:
		var d := DirectionalLight3D.new()
		d.light_color = dl[0]; d.light_energy = dl[1]; d.rotation = dl[2]
		d.light_cull_mask = VM_LAYER
		vm_cam.add_child(d)
	vm = Node3D.new()
	vm_cam.add_child(vm)
	flash = OmniLight3D.new()
	flash.light_energy = 0.0; flash.omni_range = 1.2; flash.light_cull_mask = VM_LAYER
	vm_cam.add_child(flash)
	world_flash = OmniLight3D.new()
	world_flash.light_energy = 0.0; world_flash.omni_range = 7.0
	world_flash.position = Vector3(0, 0, -0.6)
	world_flash.light_cull_mask = 0xFFFFF & ~VM_LAYER
	cam.add_child(world_flash)
	GM = {"metal": M("#2b2e32", 0.75, 0.32), "metal2": M("#4b5057", 0.7, 0.4), "poly": M("#1b1c1e", 0.0, 0.85),
		"wood": M("#6e4426", 0.0, 0.55), "skin": M("#c99d7b", 0.0, 0.7), "white": M("#dfe3e8", 0.4, 0.3),
		"glow": M("#5dff9a", 0, 1, "", 1, 1, true), "red": M("#ff3b2f", 0, 1, "", 1, 1, true), "glass": M("#88c8ff", 0.0, 0.1, "", 1.0, 0.45),
		"upg": M("#5532c8", 0.7, 0.28, "#24105e", 0.7), "upg2": M("#3a2390", 0.7, 0.35, "#1a0a44", 0.5), "cyan": M("#5ef0ff", 0, 1, "", 1, 1, true)}
	flash_s = MeshInstance3D.new()
	var fm := StandardMaterial3D.new()
	var gt := GradientTexture2D.new()
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5); gt.fill_to = Vector2(1.0, 0.5)
	var gr := Gradient.new()
	gr.set_color(0, Color(1, 1, 0.9, 1)); gr.set_color(1, Color(1, 0.6, 0.1, 0))
	gr.add_point(0.3, Color(1, 0.85, 0.4, 0.9))
	gt.gradient = gr
	fm.albedo_texture = gt
	fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	fm.cull_mode = BaseMaterial3D.CULL_DISABLED
	var am := ArrayMesh.new()
	for k in 3:
		var qm := QuadMesh.new(); qm.size = [Vector2(0.16, 0.16), Vector2(0.3, 0.09), Vector2(0.09, 0.3)][k]
		var arr := qm.get_mesh_arrays()
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for i in verts.size():
			var v := verts[i]
			if k == 1: verts[i] = Vector3(0, v.y, v.x - 0.1)
			if k == 2: verts[i] = Vector3(v.x, 0, v.y - 0.1)
		arr[Mesh.ARRAY_VERTEX] = verts
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		am.surface_set_material(k, fm)
	flash_s.mesh = am
	flash_s.material_override = fm
	flash_s.layers = VM_LAYER
	flash_s.visible = false

func build_gun(k: String, up: bool, hands: bool, vis_layer: int) -> Node3D:
	var g := Node3D.new()
	var m: Dictionary = GM.duplicate()
	if up:
		m.metal = GM.upg; m.metal2 = GM.upg2; m.poly = GM.upg2; m.wood = GM.upg
	var parts := {}
	var B := func(w: float, h: float, d: float, mt: Material, x: float, y: float, z: float, rx := 0.0, ry := 0.0, rz := 0.0) -> MeshInstance3D:
		var o := box_mesh(w, h, d, mt)
		o.position = Vector3(x, y, z)
		o.rotation_order = EULER_ORDER_XYZ
		o.rotation = Vector3(rx, ry, rz)
		o.layers = vis_layer
		g.add_child(o)
		return o
	var C := func(r: float, l: float, mt: Material, x: float, y: float, z: float, r2 := -1.0) -> MeshInstance3D:
		var o := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = r; cm.bottom_radius = r if r2 < 0 else r2; cm.height = l; cm.radial_segments = 14
		o.mesh = cm
		o.material_override = mt
		o.rotation.x = PI / 2
		o.position = Vector3(x, y, z)
		o.layers = vis_layer
		g.add_child(o)
		return o
	var grip := func(z: float, t := -0.25) -> void:
		B.call(0.032, 0.105, 0.042, m.poly, 0, -0.04, z, t)
	var muzzle := Vector3(0, 0.04, -0.4)
	match k:
		"pistol":
			parts.slide = B.call(0.03, 0.033, 0.19, m.metal, 0, 0.046, -0.06)
			for z in [-0.02, 0.0, 0.02]: B.call(0.032, 0.022, 0.003, m.metal2, 0, 0.048, z)
			B.call(0.028, 0.022, 0.15, m.poly, 0, 0.02, -0.045); grip.call(0.03); B.call(0.004, 0.025, 0.045, m.poly, 0, -0.008, -0.02)
			B.call(0.034, 0.012, 0.048, m.metal, 0, -0.096, 0.046, -0.25)
			B.call(0.007, 0.009, 0.01, m.metal, 0, 0.067, -0.145); B.call(0.022, 0.009, 0.008, m.metal, 0, 0.067, 0.025)
			C.call(0.007, 0.012, m.metal2, 0, 0.046, -0.158)
			muzzle = Vector3(0, 0.046, -0.17)
		"smg":
			B.call(0.042, 0.062, 0.27, m.metal, 0, 0.03, -0.08); C.call(0.017, 0.13, m.metal2, 0, 0.035, -0.28); C.call(0.021, 0.15, m.poly, 0, 0.035, -0.42)
			parts.mag = B.call(0.026, 0.15, 0.036, m.metal, 0, -0.085, -0.06, 0.12); grip.call(0.045, -0.2); B.call(0.026, 0.065, 0.03, m.poly, 0, -0.03, -0.19)
			for x in [-0.016, 0.016]: C.call(0.0055, 0.2, m.metal2, x, 0.025, 0.15)
			B.call(0.036, 0.075, 0.014, m.poly, 0, 0.012, 0.255)
			B.call(0.02, 0.008, 0.22, m.metal2, 0, 0.065, -0.08); B.call(0.03, 0.034, 0.05, m.poly, 0, 0.086, -0.05); C.call(0.011, 0.004, GM.red, 0, 0.09, -0.076)
			muzzle = Vector3(0, 0.035, -0.5)
		"rifle":
			B.call(0.045, 0.07, 0.3, m.metal, 0, 0.03, -0.05); B.call(0.05, 0.056, 0.3, m.wood, 0, 0.028, -0.34); C.call(0.0105, 0.2, m.metal, 0, 0.04, -0.58)
			B.call(0.008, 0.045, 0.01, m.metal, 0, 0.075, -0.47); C.call(0.015, 0.05, m.metal2, 0, 0.04, -0.7)
			parts.mag = B.call(0.03, 0.085, 0.055, m.metal, 0, -0.05, -0.08, 0.15); B.call(0.03, 0.08, 0.05, m.metal, 0, -0.125, -0.06, 0.35); grip.call(0.07, -0.3)
			B.call(0.045, 0.085, 0.27, m.wood, 0, -0.005, 0.24, 0.06); B.call(0.004, 0.03, 0.05, m.poly, 0, -0.01, 0.03)
			C.call(0.019, 0.26, m.metal, 0, 0.112, -0.06); C.call(0.026, 0.03, m.metal, 0, 0.112, -0.2); C.call(0.024, 0.03, m.metal, 0, 0.112, 0.08); C.call(0.02, 0.002, GM.glass, 0, 0.112, -0.216)
			for z in [-0.12, 0.0]: B.call(0.016, 0.03, 0.018, m.metal2, 0, 0.08, z)
			muzzle = Vector3(0, 0.04, -0.73)
		"shotgun":
			B.call(0.046, 0.072, 0.22, m.metal, 0, 0.03, -0.02); C.call(0.0135, 0.58, m.metal, 0, 0.058, -0.42); C.call(0.012, 0.46, m.metal2, 0, 0.024, -0.37)
			parts.pump = B.call(0.052, 0.048, 0.17, m.wood, 0, 0.024, -0.3)
			B.call(0.042, 0.09, 0.32, m.wood, 0, -0.015, 0.23, 0.09); grip.call(0.08, -0.35); C.call(0.0035, 0.006, m.metal2, 0, 0.074, -0.7); B.call(0.004, 0.03, 0.05, m.poly, 0, -0.01, 0.03)
			muzzle = Vector3(0, 0.058, -0.72)
		"lmg":
			B.call(0.07, 0.09, 0.36, m.metal, 0, 0.035, -0.05); C.call(0.027, 0.26, m.metal2, 0, 0.045, -0.36); C.call(0.017, 0.42, m.metal, 0, 0.045, -0.5); C.call(0.022, 0.06, m.metal2, 0, 0.045, -0.73)
			for i in 6: C.call(0.029, 0.008, m.metal, 0, 0.045, -0.26 - i * 0.04)
			parts.mag = B.call(0.085, 0.11, 0.11, m.poly, -0.02, -0.07, -0.06)
			for i in 5: B.call(0.012, 0.022, 0.02, GM.metal2, 0.04 + i * 0.004, 0.02 - i * 0.012, -0.06, 0, 0, -0.5)
			B.call(0.012, 0.045, 0.012, m.metal2, 0, 0.1, -0.06); B.call(0.012, 0.012, 0.13, m.metal2, 0, 0.125, -0.12); B.call(0.012, 0.045, 0.012, m.metal2, 0, 0.1, -0.18)
			for x in [-0.022, 0.022]: C.call(0.0055, 0.22, m.metal2, x, 0.012, -0.48)
			grip.call(0.1, -0.25); B.call(0.05, 0.09, 0.25, m.poly, 0, 0.012, 0.25)
			muzzle = Vector3(0, 0.045, -0.77)
		"blaster":
			var wm: Material = m.metal if up else GM.white
			C.call(0.042, 0.3, wm, 0, 0.04, -0.13); C.call(0.03, 0.08, wm, 0, 0.04, -0.3, 0.045)
			for z in [-0.18, -0.23, -0.28]:
				var t := MeshInstance3D.new()
				var tm := TorusMesh.new(); tm.inner_radius = 0.039; tm.outer_radius = 0.055
				t.mesh = tm; t.material_override = GM.glow; t.rotation.x = PI / 2; t.position = Vector3(0, 0.04, z); t.layers = vis_layer
				g.add_child(t)
			var s := MeshInstance3D.new()
			var sm := SphereMesh.new(); sm.radius = 0.03; sm.height = 0.06
			s.mesh = sm; s.material_override = GM.glow; s.position = Vector3(0, 0.088, -0.04); s.layers = vis_layer
			g.add_child(s)
			var cone := MeshInstance3D.new()
			var cm := CylinderMesh.new(); cm.top_radius = 0.0; cm.bottom_radius = 0.045; cm.height = 0.08
			cone.mesh = cm; cone.material_override = GM.metal; cone.rotation.x = -PI / 2; cone.position = Vector3(0, 0.04, -0.37); cone.layers = vis_layer
			g.add_child(cone)
			for sx in [-1, 1]: B.call(0.004, 0.055, 0.09, wm, sx * 0.045, 0.06, -0.06, 0, 0, sx * 0.3)
			grip.call(0.05, -0.2); B.call(0.004, 0.025, 0.04, GM.poly, 0, -0.01, 0)
			muzzle = Vector3(0, 0.04, -0.42)
	if up and k != "blaster":
		B.call(0.002, 0.008, 0.18, GM.cyan, 0.026, 0.035, -0.1); B.call(0.002, 0.008, 0.18, GM.cyan, -0.026, 0.035, -0.1)
	if hands:
		B.call(0.05, 0.075, 0.065, GM.skin, 0.004, -0.04, 0.045, -0.25)
		var lz: float = {"pistol": 0.02, "shotgun": -0.3, "smg": -0.19, "lmg": -0.33, "blaster": -0.15, "rifle": -0.3}[k]
		parts.lhand = B.call(0.05, 0.05, 0.08, GM.skin, -0.012, -0.012, lz, 0, 0, 0.3)
	g.set_meta("muzzle", muzzle)
	g.set_meta("rear", REAR[k])
	g.set_meta("parts", parts)
	return g

func style_vm() -> void:
	var g: Dictionary = gs.guns[gs.cur]
	if gun_m:
		if flash_s.get_parent() == gun_m: gun_m.remove_child(flash_s)
		gun_m.queue_free()
	gun_m = build_gun(g.k, g.up, true, VM_LAYER)
	vm.add_child(gun_m)
	var mz: Vector3 = gun_m.get_meta("muzzle")
	flash_s.position = mz
	gun_m.add_child(flash_s)
	var c := Color("#5dff9a") if g.k == "blaster" else (Color("#b89cff") if g.up else Color("#ffcc66"))
	flash.light_color = c; world_flash.light_color = c
	(flash_s.material_override as StandardMaterial3D).albedo_color = Color(c.lightened(0.4), 1.0)

func set_crate_gun(k: String) -> void:
	if crate_shown == k: return
	crate_shown = k
	for c in crate_gun.get_children(): c.queue_free()
	var g := build_gun(k, false, false, 1)
	g.scale = Vector3.ONE * 1.3
	crate_gun.add_child(g)

# ---------- audio: simple synthesised effects, like the web version ----------
var snd := {}
var amb: AudioStreamPlayer
var players: Array = []
var pidx := 0

func _tone(buf: PackedFloat32Array, off: float, f: float, d: float, type: String, v: float, slide := 0.0) -> PackedFloat32Array:
	var n := int(d * SR)
	var o := int(off * SR)
	if buf.size() < o + n: buf.resize(o + n)
	var ph := 0.0
	for i in n:
		var t := float(i) / n
		var fr := f * pow(slide, t) if slide > 0.0 else f
		ph += fr / SR
		var p := fmod(ph, 1.0)
		var x: float
		match type:
			"square": x = 1.0 if p < 0.5 else -1.0
			"sawtooth": x = 2.0 * p - 1.0
			"triangle": x = 1.0 - 4.0 * abs(p - 0.5)
			_: x = sin(TAU * ph)
		buf[o + i] += x * v * pow(0.001 / v, t)
	return buf

func _noise(buf: PackedFloat32Array, off: float, d: float, v: float, lp: float) -> PackedFloat32Array:
	var n := int(d * SR)
	var o := int(off * SR)
	if buf.size() < o + n: buf.resize(o + n)
	var a := 1.0 - exp(-TAU * lp / SR)
	var y := 0.0
	for i in n:
		var x := (randf() * 2.0 - 1.0) * pow(1.0 - float(i) / n, 2)
		y += a * (x - y)
		buf[o + i] += y * v * 2.2
	return buf

func _wav(buf: PackedFloat32Array) -> AudioStreamWAV:
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = SR
	w.stereo = false
	var data := PackedByteArray()
	data.resize(buf.size() * 2)
	for i in buf.size():
		data.encode_s16(i * 2, int(clamp(buf[i], -1.0, 1.0) * 32000.0))
	w.data = data
	return w

func setup_audio() -> void:
	for k in W:
		var b := _noise(PackedFloat32Array(), 0, 0.35 if k == "shotgun" else 0.18, 0.5 if k in ["lmg", "shotgun"] else 0.35, 4000.0 if k == "blaster" else 1500.0)
		if k == "blaster": b = _tone(b, 0, 900, 0.25, "square", 0.08, 0.3)
		snd["shot_" + k] = _wav(b)
	snd.empty = _wav(_tone(PackedFloat32Array(), 0, 1400, 0.04, "square", 0.05))
	snd.hit = _wav(_tone(PackedFloat32Array(), 0, 1800, 0.03, "square", 0.04))
	snd.buy = _wav(_tone(_tone(PackedFloat32Array(), 0, 660, 0.1, "triangle", 0.12), 0.09, 990, 0.15, "triangle", 0.12))
	snd.deny = _wav(_tone(PackedFloat32Array(), 0, 160, 0.2, "sawtooth", 0.08))
	for i in 4: snd["groan" + str(i)] = _wav(_tone(PackedFloat32Array(), 0, 70 + i * 12, 0.9, "sawtooth", 0.05, 0.7))
	snd.hurt = _wav(_tone(_noise(PackedFloat32Array(), 0, 0.25, 0.4, 600), 0, 110, 0.3, "sawtooth", 0.08, 0.5))
	snd.board = _wav(_noise(PackedFloat32Array(), 0, 0.12, 0.3, 900))
	var rb := PackedFloat32Array()
	for i in 3: rb = _tone(rb, i * 0.25, [110.0, 146.8, 164.8][i], 1.6, "sawtooth", 0.07, 0.98)
	snd.round = _wav(rb)
	var pb := PackedFloat32Array()
	for i in 4: pb = _tone(pb, i * 0.08, [523.0, 659.0, 784.0, 1046.0][i], 0.18, "triangle", 0.1)
	snd.power = _wav(pb)
	var bb := PackedFloat32Array()
	for i in 8: bb = _tone(bb, i * 0.18, 500 + ((i * 37) % 7) * 90, 0.12, "triangle", 0.06)
	snd.box = _wav(bb)
	snd.reload = _wav(_tone(_tone(PackedFloat32Array(), 0, 300, 0.05, "square", 0.05), 0.25, 220, 0.06, "square", 0.05))
	snd.knife = _wav(_noise(PackedFloat32Array(), 0, 0.08, 0.2, 3000))
	snd.stairs = _wav(_noise(PackedFloat32Array(), 0, 0.6, 0.4, 700))
	for i in 3: snd["step" + str(i)] = _wav(_noise(PackedFloat32Array(), 0, 0.07, 0.14 + i * 0.02, 380 + i * 90))
	snd.hit = _wav(_tone(_noise(PackedFloat32Array(), 0, 0.09, 0.3, 500), 0, 1800, 0.03, "square", 0.03))
	# looping night wind
	var wind := PackedFloat32Array()
	wind.resize(SR * 6)
	var y := 0.0
	for i in wind.size():
		y += 0.012 * ((randf() * 2 - 1) - y)
		var env_a := 0.5 + 0.5 * sin(TAU * i / float(wind.size()) * 2.0) * sin(TAU * i / float(wind.size()) * 3.0)
		wind[i] = y * (1.2 + env_a * 1.6)
	var ww := _wav(wind)
	ww.loop_mode = AudioStreamWAV.LOOP_FORWARD
	ww.loop_end = wind.size()
	amb = AudioStreamPlayer.new()
	amb.stream = ww
	amb.volume_db = -6.0
	add_child(amb)
	for i in 12:
		var p := AudioStreamPlayer.new()
		add_child(p)
		players.append(p)

func play(name: String) -> void:
	if not snd.has(name): return
	var p: AudioStreamPlayer = players[pidx]
	pidx = (pidx + 1) % players.size()
	p.stream = snd[name]
	p.play()

# ---------- HUD ----------
var hud := {}
var msg_t := 0.0
var hit_t := 0.0
var start_panel: Control
var over_panel: Control
var over_text: Label
var tbtns := {}
var joy_ui: Control

class Cross extends Control:
	var spread := 0.0
	var hit := 0.0
	var kill := false
	func _draw() -> void:
		var c := size / 2
		var g := 7.0 + spread * 26.0
		var col := Color(1, 1, 1, 0.85)
		for d in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
			draw_line(c + d * g, c + d * (g + 9), Color(0, 0, 0, 0.5), 4)
			draw_line(c + d * g, c + d * (g + 9), col, 2)
		if hit > 0:
			var hc := Color(1, 0.25, 0.2, hit * 8) if kill else Color(1, 1, 1, hit * 8)
			for d in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
				draw_line(c + d * 6, c + d * 13, hc, 3)

class Joy extends Control:
	var knob := Vector2()
	func _draw() -> void:
		draw_circle(Vector2(60, 60), 58, Color(1, 1, 1, 0.12))
		draw_arc(Vector2(60, 60), 58, 0, TAU, 48, Color(1, 1, 1, 0.35), 3)
		draw_circle(Vector2(60, 60) + knob, 24, Color(1, 1, 1, 0.45))

func lbl(parent: Node, size: int, col := Color.WHITE, outline := 6) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("outline_size", outline)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func setup_hud() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 2
	add_child(layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(root)
	hud.root = root
	var dmg := ColorRect.new()
	dmg.set_anchors_preset(Control.PRESET_FULL_RECT)
	dmg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = "shader_type canvas_item; uniform float a = 0.0; void fragment(){ vec2 d = UV - 0.5; float v = smoothstep(0.25, 0.75, length(d) * 1.3); COLOR = vec4(0.55, 0.0, 0.0, v * a); }"
	var smat := ShaderMaterial.new(); smat.shader = sh
	dmg.material = smat
	root.add_child(dmg)
	hud.dmg = smat
	var th := Theme.new()
	var bn := StyleBoxFlat.new(); bn.bg_color = Color("#6e1a16"); bn.set_corner_radius_all(6); bn.border_color = Color("#e8463a"); bn.set_border_width_all(2)
	bn.content_margin_left = 24; bn.content_margin_right = 24
	var bh := bn.duplicate(); bh.bg_color = Color("#9a2a20")
	var bp := bn.duplicate(); bp.bg_color = Color("#4a100e")
	th.set_stylebox("normal", "Button", bn); th.set_stylebox("hover", "Button", bh); th.set_stylebox("pressed", "Button", bp); th.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	th.set_color("font_color", "Button", Color("#f3e9dc")); th.set_color("font_hover_color", "Button", Color.WHITE)
	root.theme = th
	for pn in ["ptsbox", "ammobox"]:
		var pb := Panel.new()
		var sbx := StyleBoxFlat.new(); sbx.bg_color = Color(0, 0, 0, 0.45); sbx.set_corner_radius_all(8)
		sbx.border_color = Color(1, 1, 1, 0.08); sbx.set_border_width_all(1)
		pb.add_theme_stylebox_override("panel", sbx)
		pb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		root.add_child(pb)
		hud[pn] = pb
	hud.round = lbl(root, 84, Color("#b3241b"), 12)
	hud.round.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hud.round.position = Vector2(24, -110)
	hud.pts = lbl(root, 30, Color("#ffe08a"))
	hud.pw = lbl(root, 22, Color("#ffffff"))
	hud.gun = lbl(root, 24)
	hud.ammo = lbl(root, 30)
	hud.prompt = lbl(root, 24)
	hud.prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud.msg = lbl(root, 40, Color("#ffd9a0"), 8)
	hud.msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud.cross = Cross.new()
	hud.cross.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud.cross.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.cross.visible = false
	root.add_child(hud.cross)
	hud.hm = hud.cross
	# touch controls
	joy_ui = Joy.new()
	joy_ui.size = Vector2(120, 120)
	joy_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	joy_ui.visible = false
	root.add_child(joy_ui)
	for b in ["fire", "use", "reload", "swap", "knife"]:
		var p := Panel.new()
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.8, 0.15, 0.1, 0.45) if b == "fire" else Color(1, 1, 1, 0.14)
		sb.set_corner_radius_all(200)
		sb.border_color = Color(1, 1, 1, 0.35)
		sb.set_border_width_all(2)
		p.add_theme_stylebox_override("panel", sb)
		p.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var l := lbl(p, 20, Color.WHITE, 4)
		l.text = {"fire": "FIRE", "use": "USE", "reload": "RELOAD", "swap": "SWAP", "knife": "KNIFE"}[b]
		l.set_anchors_preset(Control.PRESET_FULL_RECT)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		p.visible = false
		root.add_child(p)
		tbtns[b] = p
	# start screen
	start_panel = overlay(root)
	var vb: VBoxContainer = start_panel.get_child(0).get_child(0)
	var t := lbl(vb, 64, Color("#e8463a"), 12); t.text = "LAST STAND"
	var t1 := lbl(vb, 30, Color("#f3e9dc"), 8); t1.text = "AT NUMBER 37"
	var t2 := lbl(vb, 16, Color("#9aa3b8"), 4); t2.text = "37 Budock Terrace  ·  Godot edition"
	best_lbl = lbl(vb, 18, Color("#ffd27a"), 4)
	best_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var best := load_best()
	best_lbl.text = ("Best: round %d" % best) if best > 0 else ""
	t1.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var help := lbl(vb, 18, Color("#cfd6e6"), 4)
	help.autowrap_mode = TextServer.AUTOWRAP_WORD
	help.custom_minimum_size = Vector2(520, 0)
	help.text = ("Left side: move.  Right side: look.  Use the buttons to fire, reload, swap, knife and use." if touch else
		"WASD move, Shift run, mouse look, click fire\nR reload, E use (hold to rebuild boards), Q swap, V knife") + \
		"\n\nBoard up the doors, buy guns off the walls, clear the stairs, find the perks and the mystery crate. Survive as many rounds as you can."
	for l in [t, t2, help]: l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var play_b := button(vb, "Play")
	play_b.pressed.connect(start_game)
	var house_b := button(vb, "Back to the house")
	house_b.pressed.connect(func(): if OS.has_feature("web"): JavaScriptBridge.eval("location.href='/house/'"))
	# game over
	over_panel = overlay(root)
	over_panel.visible = false
	var vb2: VBoxContainer = over_panel.get_child(0).get_child(0)
	var go := lbl(vb2, 56, Color("#e8463a"), 10); go.text = "YOU DIED"; go.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	over_text = lbl(vb2, 22); over_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var again := button(vb2, "Play again")
	again.pressed.connect(reset_game)
	layout_hud()
	get_viewport().size_changed.connect(layout_hud)

var best_lbl: Label
func load_best() -> int:
	var c := ConfigFile.new()
	if c.load("user://best.cfg") == OK: return int(c.get_value("game", "best", 0))
	return 0
func save_best(r: int) -> void:
	var c := ConfigFile.new()
	c.set_value("game", "best", r)
	c.save("user://best.cfg")

func overlay(root: Control) -> Control:
	var bg := ColorRect.new()
	bg.color = Color(0.03, 0.03, 0.05, 0.72)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	var cc := CenterContainer.new()
	cc.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.add_child(cc)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	cc.add_child(vb)
	return bg

func button(parent: Node, txt: String) -> Button:
	var b := Button.new()
	b.text = txt
	b.add_theme_font_size_override("font_size", 26)
	b.custom_minimum_size = Vector2(260, 60)
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	parent.add_child(b)
	return b

func vsize() -> Vector2: return get_viewport().get_visible_rect().size

func btn_rects() -> Dictionary:
	var s := vsize()
	var r := 70.0
	var fire_c := Vector2(s.x - 110, s.y - 150)
	return {"fire": Rect2(fire_c - Vector2(r, r) * 1.3, Vector2(r, r) * 2.6),
		"use": Rect2(fire_c + Vector2(-230, -10) - Vector2(r, r) * 0.7, Vector2(r, r) * 1.4),
		"reload": Rect2(fire_c + Vector2(-170, -140) - Vector2(r, r) * 0.7, Vector2(r, r) * 1.4),
		"swap": Rect2(fire_c + Vector2(-40, -210) - Vector2(r, r) * 0.7, Vector2(r, r) * 1.4),
		"knife": Rect2(fire_c + Vector2(-260, 60) - Vector2(r, r) * 0.7, Vector2(r, r) * 1.4)}

func layout_hud() -> void:
	var s := vsize()
	hud.round.position = Vector2(28, s.y - 120)
	hud.pts.position = Vector2(38, s.y - 168)
	hud.ptsbox.position = Vector2(26, s.y - 172); hud.ptsbox.size = Vector2(150, 44)
	hud.ptsbox.visible = gs.started
	hud.pw.position = Vector2(30, 24)
	hud.gun.position = Vector2(s.x - 330, s.y - 120) if not touch else Vector2(30, 24 + 34)
	hud.ammo.position = Vector2(s.x - 330, s.y - 88) if not touch else Vector2(30, 24 + 66)
	hud.ammobox.position = hud.gun.position - Vector2(14, 8); hud.ammobox.size = Vector2(230, 80)
	hud.ammobox.visible = gs.started
	hud.prompt.position = Vector2(0, s.y * 0.62); hud.prompt.size = Vector2(s.x, 40)
	hud.msg.position = Vector2(0, s.y * 0.22); hud.msg.size = Vector2(s.x, 60)

	var rects := btn_rects()
	for b in tbtns:
		tbtns[b].position = rects[b].position
		tbtns[b].size = rects[b].size

func float_pts(n: int) -> void:
	var l := lbl(hud.root, 26, Color("#ffe08a"))
	l.text = "+" + str(n)
	var s := vsize()
	l.position = Vector2(150 + randf() * 40, s.y - 170)
	var tw := create_tween()
	tw.tween_property(l, "position:y", l.position.y - 60, 0.9)
	tw.parallel().tween_property(l, "modulate:a", 0.0, 0.9)
	tw.tween_callback(l.queue_free)

func add_pts(n: int) -> void:
	n *= 2 if gs.dbl > 0 else 1
	gs.pts += n
	float_pts(n)

func up_hud() -> void:
	var g: Dictionary = gs.guns[gs.cur]
	var s := st(g)
	hud.round.text = str(gs.round) if gs.round > 0 else ""
	hud.pts.text = str(gs.pts)
	hud.gun.text = s.n
	hud.ammo.text = "Reloading" if gs.rlT > 0 else "%d / %d" % [g.mag, g.res]
	var pw := []
	if gs.insta > 0: pw.append("Insta-kill %d" % ceil(gs.insta))
	if gs.dbl > 0: pw.append("Double points %d" % ceil(gs.dbl))
	hud.pw.text = "   ".join(pw)
	hud.dmg.set_shader_parameter("a", max(0.0, 1.0 - gs.hp / gs.maxhp) * 0.95)

func say(t: String, d := 2.5) -> void:
	hud.msg.text = t
	hud.msg.modulate.a = 1.0
	msg_t = d

# ================= GAME FLOW =================
func start_game() -> void:
	start_panel.visible = false
	hud.cross.visible = true
	gs = fresh()
	gs.started = true
	pos = Vector3(X(425), 0, Z(1300)); feet = 0.0; yaw = PI; pitch = 0.0
	var f := floor_at(pos.x, pos.z)
	if f != INF: feet = f
	cam.fov = 75
	if not amb.playing: amb.play()
	call_deferred("layout_hud")
	style_vm()
	next_round()
	if touch:
		for b in tbtns: tbtns[b].visible = true
	elif not OS.has_feature("web") or true:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func next_round() -> void:
	gs.round += 1
	gs.toSpawn = min(80, 6 + (gs.round - 1) * 3)
	gs.spawnT = 1.5
	gs.drops = 0
	play("round")
	say("Round %d" % gs.round, 3)

func hit_player() -> void:
	if not gs.alive: return
	gs.hp -= 50
	gs.hurtT = 0.0
	shake = 0.5
	play("hurt")
	if gs.hp <= 0:
		gs.alive = false
		game_over()

func game_over() -> void:
	gs.trig = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	over_panel.visible = true
	var r: int = gs.round - 1
	var best := load_best()
	var rec := ""
	if r > best:
		save_best(r); rec = "\nNew best!"
		best_lbl.text = "Best: round %d" % r
	over_text.text = "You survived %d %s with %d kills%s" % [r, "round" if r == 1 else "rounds", gs.kills, rec]
	for b in tbtns: tbtns[b].visible = false

func reset_game() -> void:
	over_panel.visible = false
	for z in zs: z.g.queue_free()
	zs.clear()
	for p in pws:
		p.node.queue_free()
	pws.clear()
	for b in bars:
		for m in b.b: show_solid(m, true)
		b.n = b.b.size()
	for d in debris: show_solid(d, true)
	stairs_open = false
	crate_state = "idle"; crate_gun.visible = false; crate_lid.position.y = 1.26
	start_game()

# ================= WALKING =================
func floor_at(x: float, z: float) -> float:
	var h := ray(Vector3(x, feet + STEP, z), Vector3(x, feet + STEP - 9.0, z))
	return h.position.y if not h.is_empty() else INF

func blocked(x: float, z: float, dx: float, dz: float, d: float) -> bool:
	var dir := Vector3(dx, 0, dz).normalized()
	for hf in [[0.22, d + 0.06], [0.5, d + R], [1.3, d + R], [1.75, d + R]]:
		var o := Vector3(x, feet + hf[0], z)
		if not ray(o, o + dir * hf[1]).is_empty(): return true
	return false

var jx := 0.0
var jy := 0.0

func walk_step(dt: float) -> void:
	var f := Input.get_action_strength("move_f") - Input.get_action_strength("move_b") - jy
	var s := Input.get_action_strength("move_r") - Input.get_action_strength("move_l") + jx
	var m := Vector2(f, s).length()
	if m > 1.0:
		f /= m; s /= m
	var sp := (2.8 if Input.is_action_pressed("sprint") or Vector2(jx, jy).length() > 0.95 else 1.5) * dt
	var fx := -sin(yaw)
	var fz := -cos(yaw)
	var rx := cos(yaw)
	var rz := -sin(yaw)
	var dx := (fx * f + rx * s) * sp
	var dz := (fz * f + rz * s) * sp
	if abs(dx) > 1e-5 and not blocked(pos.x, pos.z, sign(dx), 0, abs(dx)) and floor_at(pos.x + dx, pos.z) != INF: pos.x += dx
	if abs(dz) > 1e-5 and not blocked(pos.x, pos.z, 0, sign(dz), abs(dz)) and floor_at(pos.x, pos.z + dz) != INF: pos.z += dz
	for u in [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]:
		for h in [0.5, 1.3]:
			var o := Vector3(pos.x, feet + h, pos.z)
			var hit := ray(o, o + u * R)
			if not hit.is_empty():
				var push: float = R - o.distance_to(hit.position)
				if floor_at(pos.x - u.x * push, pos.z - u.z * push) != INF:
					pos.x -= u.x * push; pos.z -= u.z * push
				break
	var fl := floor_at(pos.x, pos.z)
	if fl != INF: feet += (fl - feet) * min(1.0, dt * 12.0)
	pitch = clamp(pitch, -1.3, 1.3)
	cam.position = Vector3(pos.x, feet + EYE, pos.z)
	cam.rotation = Vector3(pitch, yaw, 0)

# ================= INPUT =================
var joy_id := -1
var joy_o := Vector2()
var look_id := -1
var look_p := Vector2()
var touch_btn := {}

func button_at(p: Vector2) -> String:
	var rects := btn_rects()
	for b in rects:
		var r: Rect2 = rects[b]
		if p.distance_to(r.get_center()) < r.size.x * 0.5: return b
	return ""

func press_btn(b: String, down: bool) -> void:
	match b:
		"fire": gs.trig = down
		"use":
			if down: gs.use = true
			gs.useHeld = down
		"reload": if down: reload()
		"swap": if down: swap()
		"knife": if down: knife()

func playing() -> bool: return gs.started and gs.alive

func _input(e: InputEvent) -> void:
	if e is InputEventScreenTouch:
		touch = true
		if not playing(): return
		if e.pressed:
			var b := button_at(e.position)
			if b != "":
				touch_btn[e.index] = b
				press_btn(b, true)
			elif e.position.x < vsize().x * 0.5 and joy_id == -1:
				joy_id = e.index; joy_o = e.position
				joy_ui.position = e.position - Vector2(60, 60); joy_ui.knob = Vector2(); joy_ui.visible = true; joy_ui.queue_redraw()
			elif look_id == -1:
				look_id = e.index; look_p = e.position
		else:
			if touch_btn.has(e.index):
				press_btn(touch_btn[e.index], false); touch_btn.erase(e.index)
			if e.index == joy_id:
				joy_id = -1; jx = 0; jy = 0; joy_ui.visible = false
			if e.index == look_id: look_id = -1
		get_viewport().set_input_as_handled()
	elif e is InputEventScreenDrag:
		if not playing(): return
		if e.index == joy_id:
			var d: Vector2 = e.position - joy_o
			if d.length() > 50: d = d.normalized() * 50
			jx = d.x / 50; jy = d.y / 50
			joy_ui.knob = d; joy_ui.queue_redraw()
		elif e.index == look_id:
			yaw -= (e.position.x - look_p.x) * 0.006
			pitch -= (e.position.y - look_p.y) * 0.006
			look_p = e.position
		get_viewport().set_input_as_handled()
	elif e is InputEventMouseMotion:
		if e.device == -1: return
		if playing() and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			yaw -= e.relative.x * 0.0025
			pitch -= e.relative.y * 0.0025
	elif e is InputEventMouseButton:
		if e.device == -1 or not playing(): return
		if e.button_index == MOUSE_BUTTON_LEFT:
			if e.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
				return
			gs.trig = e.pressed
	elif e is InputEventKey and playing():
		if e.is_action_pressed("reload"): reload()
		if e.is_action_pressed("swap"): swap()
		if e.is_action_pressed("knife"): knife()
		if e.is_action_pressed("use"): gs.use = true
		if e.is_action("use"): gs.useHeld = e.pressed
		if e.is_action("fire_key"): gs.trig = e.pressed
		if e.pressed and e.physical_keycode == KEY_ESCAPE: Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

# ================= COMBAT =================
func fire() -> bool:
	var g: Dictionary = gs.guns[gs.cur]
	var s := st(g)
	if gs.rlT > 0 or gs.fireT > 0: return false
	if g.mag <= 0:
		if g.res > 0: reload()
		else: play("empty")
		gs.fireT = 0.25
		return true
	g.mag -= 1
	gs.fireT = s.rate
	play("shot_" + g.k)
	kick = 1.0
	flash.light_energy = 3.0; world_flash.light_energy = 2.5; flash_s.visible = true; flash_s.rotation.z = randf() * 3
	get_tree().create_timer(0.045).timeout.connect(func(): flash.light_energy = 0.0; world_flash.light_energy = 0.0; flash_s.visible = false)
	var pel: int = s.get("pel", 1)
	var vs := vsize()
	for i in pel:
		var sp: float = s.get("spread", 0.012)
		var p := vs / 2 + Vector2((randf() - 0.5) * sp * 2 * vs.x / 2, (randf() - 0.5) * sp * 2 * vs.y / 2)
		var from := cam.project_ray_origin(p)
		var to := from + cam.project_ray_normal(p) * 60.0
		var h := ray(from, to, 3)
		if h.is_empty(): continue
		if s.has("splash"):
			boom(h.position)
			for z in zs:
				if not z.dead and z.g.position.distance_to(h.position) < s.splash + 0.5: hurt_z(z, s.dmg, "body")
			continue
		var col: Object = h.collider
		if col and col.has_meta("z"):
			burst(h.position, h.normal, Color("#6a0b0b"), 14, 3.0, 0.035, 9.8, 0.6)
		else:
			burst(h.position, h.normal, Color("#b9b1a3"), 8, 2.2, 0.02, 6.0, 0.4)
			hole(h.position, h.normal)
		if col and col.has_meta("z"):
			var z = col.get_meta("z")
			var head: bool = col.get_meta("head")
			var mult := (2.0 if head and not s.has("pel") else 1.0) * (0.5 if s.has("pel") and from.distance_to(h.position) > 6 else 1.0)
			hurt_z(z, s.dmg * mult, "head" if head else "body")
	if g.mag == 0 and g.res > 0:
		get_tree().create_timer(0.2).timeout.connect(reload)
	return true

func burst(p: Vector3, n: Vector3, col: Color, amount: int, speed: float, size: float, grav := 9.8, life := 0.6) -> void:
	var ps := CPUParticles3D.new()
	ps.one_shot = true
	ps.amount = amount
	ps.lifetime = life
	ps.explosiveness = 1.0
	ps.direction = n
	ps.spread = 50.0
	ps.initial_velocity_min = speed * 0.4
	ps.initial_velocity_max = speed
	ps.gravity = Vector3(0, -grav, 0)
	ps.scale_amount_min = 0.5
	ps.scale_amount_max = 1.3
	var bm := BoxMesh.new()
	bm.size = Vector3.ONE * size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = 0.6
	bm.material = mat
	ps.mesh = bm
	ps.position = p
	add_child(ps)
	ps.emitting = true
	get_tree().create_timer(life + 0.4).timeout.connect(ps.queue_free)

var holes: Array = []
var hole_mat: StandardMaterial3D
func hole(p: Vector3, n: Vector3) -> void:
	if not hole_mat:
		hole_mat = StandardMaterial3D.new()
		var gt := GradientTexture2D.new()
		gt.fill = GradientTexture2D.FILL_RADIAL
		gt.fill_from = Vector2(0.5, 0.5); gt.fill_to = Vector2(1.0, 0.5)
		var gr := Gradient.new()
		gr.set_color(0, Color(0.05, 0.04, 0.03, 0.95)); gr.set_color(1, Color(0.1, 0.08, 0.06, 0.0))
		gr.add_point(0.45, Color(0.12, 0.1, 0.08, 0.7))
		gt.gradient = gr
		hole_mat.albedo_texture = gt
		hole_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		hole_mat.roughness = 1.0
	var q := MeshInstance3D.new()
	var qm := QuadMesh.new(); qm.size = Vector2(0.07, 0.07)
	q.mesh = qm
	q.material_override = hole_mat
	q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(q)
	var up := Vector3.RIGHT if abs(n.y) > 0.9 else Vector3.UP
	q.global_transform = Transform3D(Basis.looking_at(-n, up), p + n * 0.004)
	holes.append(q)
	if holes.size() > 80: holes.pop_front().queue_free()

func boom(p: Vector3) -> void:
	var m := MeshInstance3D.new()
	var sm := SphereMesh.new(); sm.radius = 0.6; sm.height = 1.2
	m.mesh = sm
	var mat := M("#5dff9a", 0, 1, "", 1, 0.7, true)
	m.material_override = mat
	m.position = p
	add_child(m)
	var tw := create_tween()
	tw.tween_property(m, "scale", Vector3.ONE * 2.75, 0.35)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, 0.35)
	tw.tween_callback(m.queue_free)

func reload() -> void:
	var g: Dictionary = gs.guns[gs.cur]
	var s := st(g)
	if gs.rlT > 0 or g.mag >= s.mag or g.res <= 0: return
	gs.rlT = s.rl * (0.5 if gs.quick else 1.0)
	play("reload")

func knife() -> void:
	if gs.knifeT > 0: return
	gs.knifeT = 0.6
	play("knife")
	var fwd := Vector3(-sin(yaw), 0, -cos(yaw))
	for z in zs:
		if z.dead: continue
		var d: Vector3 = z.g.position - pos
		d.y = 0
		if d.length() < 1.5 and abs(z.g.position.y - feet) < 1.0 and d.normalized().dot(fwd) > 0.6:
			if gs.insta > 0 or z.hp <= 150:
				z.hp = 0; kill_z(z, "knife")
			else: hurt_z(z, 150, "body")
			break

func swap() -> void:
	if gs.guns.size() < 2: return
	gs.cur = 1 - gs.cur
	gs.rlT = 0.0
	style_vm()

# ================= ZOMBIES =================
class Zom:
	var g: Node3D
	var hp: float
	var node: String
	var lp: Node3D
	var rp: Node3D
	var la: Node3D
	var ra: Node3D
	var mats: Array = []
	var bodies: Array = []
	var sp: float
	var t: float
	var atkT := 0.0
	var losT := 0.0
	var los := false
	var dead := false
	var deadT := 0.0
	var growlT := 0.0
	var inside := false
	var direct := false
	var flashT := 0.0
	var tp: Node3D
	var rise := 0.0
	var riseY := 0.0

var zs: Array = []
const SKIN := ["#7d8a6a", "#8a8f6c", "#6e7d63"]
const SHIRT := ["#5a4a3a", "#3d4a5c", "#6b3b3b", "#4a4a4a", "#5c5a3a"]

func zpart(z: Zom, parent: Node3D, w: float, h: float, d: float, mat: Material, p: Vector3, head := false) -> void:
	var mi := box_mesh(w, h, d, mat)
	mi.position = p
	parent.add_child(mi)
	var sb := StaticBody3D.new()
	sb.collision_layer = 2
	sb.collision_mask = 0
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new(); bs.size = Vector3(w, h, d)
	cs.shape = bs
	sb.add_child(cs)
	sb.set_meta("z", z)
	sb.set_meta("head", head)
	mi.add_child(sb)
	z.bodies.append(sb)

func spawn_z() -> void:
	var sp_id: String = ["s1", "s2", "g_sp", "g_sp2", "y_sp"][randi() % 5]
	var z := Zom.new()
	var g := Node3D.new()
	z.g = g
	var sk := M(SKIN[randi() % 3])
	var sh := M(SHIRT[randi() % 5])
	var tr := M("#2b2b33")
	z.mats = [sk, sh, tr]
	var eye := M("#ffb000", 0, 1, "#ffae00", 4.0)
	var blood := M("#4a0a0a", 0.0, 0.4)
	var shoe := M("#1c1a18")
	var hand := M(SKIN[randi() % 3])
	z.mats.append(hand)
	# torso leans forward from the hips
	var tp := Node3D.new(); tp.position = Vector3(0, 0.85, 0); tp.rotation.x = 0.22 + randf() * 0.1; g.add_child(tp)
	zpart(z, tp, 0.42, 0.6, 0.24, sh, Vector3(0, 0.3, 0))
	zpart(z, tp, 0.26, 0.28, 0.26, sk, Vector3(0, 0.76, 0.06), true)
	var jaw := box_mesh(0.2, 0.06, 0.2, M("#3a2a26")); jaw.position = Vector3(0, 0.6, 0.1); tp.add_child(jaw)
	for ex in [-0.06, 0.06]:
		var e := box_mesh(0.055, 0.035, 0.01, eye)
		e.position = Vector3(ex, 0.79, 0.195)
		tp.add_child(e)
	# stains and torn hem
	var st1 := box_mesh(0.16 + randf() * 0.08, 0.12 + randf() * 0.1, 0.01, blood); st1.position = Vector3((randf() - 0.5) * 0.2, 0.3 + randf() * 0.15, 0.125); tp.add_child(st1)
	for i in 3:
		var rip := box_mesh(0.09, 0.06 + randf() * 0.1, 0.02, sh); rip.position = Vector3(-0.14 + i * 0.14, -0.02 - randf() * 0.05, 0.11); rip.rotation.z = (randf() - 0.5) * 0.5; tp.add_child(rip)
	z.lp = Node3D.new(); z.lp.position = Vector3(-0.11, 0.85, 0); g.add_child(z.lp)
	z.rp = Node3D.new(); z.rp.position = Vector3(0.11, 0.85, 0); g.add_child(z.rp)
	for lp in [z.lp, z.rp]:
		zpart(z, lp, 0.16, 0.85, 0.18, tr, Vector3(0, -0.42, 0))
		var sb := box_mesh(0.17, 0.08, 0.26, shoe); sb.position = Vector3(0, -0.82, 0.04); lp.add_child(sb)
	z.la = Node3D.new(); z.la.position = Vector3(-0.28, 0.53, 0.02); tp.add_child(z.la)
	z.ra = Node3D.new(); z.ra.position = Vector3(0.28, 0.53, 0.02); tp.add_child(z.ra)
	for arm in [z.la, z.ra]:
		zpart(z, arm, 0.12, 0.12, 0.6, sk, Vector3(0, -0.04, 0.28))
		var hm := box_mesh(0.11, 0.06, 0.14, hand); hm.position = Vector3(0, -0.05, 0.62); hm.rotation.x = 0.3; arm.add_child(hm)
	z.tp = tp
	g.scale = Vector3.ONE * (0.9 + randf() * 0.2)
	g.position = N[sp_id].p + Vector3((randf() - 0.5) * 0.6, 0, (randf() - 0.5) * 0.6)
	add_child(g)
	# climb out of the ground
	z.riseY = g.position.y
	z.rise = 1.0
	g.position.y -= 1.7
	burst(Vector3(g.position.x, z.riseY + 0.05, g.position.z), Vector3.UP, Color("#3b2c20"), 26, 3.0, 0.06, 9.8, 1.0)
	var r: int = gs.round
	z.hp = 150.0 + 100.0 * (r - 1) if r < 10 else 950.0 * pow(1.1, r - 9)
	var run: bool = r >= 4 and randf() < min(0.8, (r - 3) * 0.15)
	z.sp = 2.3 + randf() * 0.3 if run else 0.85 + randf() * 0.25 + min(0.5, r * 0.05)
	z.node = sp_id
	z.t = randf() * 6
	z.losT = randf() * 0.3
	z.growlT = 2 + randf() * 6
	zs.append(z)

func kill_z(z: Zom, how: String) -> void:
	if z.dead: return
	z.dead = true
	z.deadT = 0.0
	for b in z.bodies: b.collision_layer = 0
	gs.kills += 1
	hud.cross.kill = true; hit_t = 0.14
	burst(z.g.position + Vector3(0, 1.2, 0), Vector3.UP, Color("#5a0909"), 22, 3.5, 0.045, 9.8, 0.8)
	add_pts(100 if how == "head" else (130 if how == "knife" else 60))
	if gs.drops < 4 and randf() < 0.035:
		gs.drops += 1
		drop_power(z.g.position)

func hurt_z(z: Zom, d: float, how: String) -> void:
	if z.dead: return
	if gs.insta > 0: d = 1e9
	z.hp -= d
	add_pts(10)
	play("hit")
	hit_t = max(hit_t, 0.09)
	hud.cross.kill = false
	z.flashT = 0.08
	if z.tp: z.tp.rotation.z = (randf() - 0.5) * 0.5
	for m in z.mats:
		m.emission_enabled = true; m.emission = Color("#550000")
	if z.hp <= 0: kill_z(z, how)

func z_floor(x: float, y: float, z: float) -> float:
	var h := ray(Vector3(x, y + 0.7, z), Vector3(x, y - 2.3, z))
	return h.position.y if not h.is_empty() else y

# ---------- power-ups ----------
var pws: Array = []
const PWD := {"ammo": ["Max Ammo", "#4dd2ff"], "insta": ["Insta-Kill", "#ffffff"], "dbl": ["Double Points", "#ffd84d"], "nuke": ["Nuke", "#ff6a3d"], "carp": ["Carpenter", "#c58a4d"]}

func drop_power(p: Vector3) -> void:
	var keys := PWD.keys()
	var k: String = keys[randi() % keys.size()]
	var node := Node3D.new()
	node.position = p + Vector3(0, 1.0, 0)
	var lb := Label3D.new()
	lb.text = PWD[k][0]
	lb.font_size = 72
	lb.pixel_size = 0.004
	lb.outline_size = 12
	lb.modulate = Color(PWD[k][1])
	lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lb.no_depth_test = true
	node.add_child(lb)
	var l := OmniLight3D.new()
	l.light_color = Color(PWD[k][1]); l.light_energy = 1.5; l.omni_range = 3.0
	node.add_child(l)
	add_child(node)
	pws.append({"k": k, "node": node, "t": 20.0})

func take_power(k: String) -> void:
	play("power")
	say(PWD[k][0] + "!")
	match k:
		"ammo":
			for g in gs.guns: g.res = st(g).res
		"insta": gs.insta = 30.0
		"dbl": gs.dbl = 30.0
		"nuke":
			for z in zs:
				if not z.dead:
					z.dead = true; z.deadT = 0.0; gs.kills += 1
					for b in z.bodies: b.collision_layer = 0
			gs.pts += 400; float_pts(400)
		"carp":
			for b in bars:
				for m in b.b: show_solid(m, true)
				b.n = b.b.size()
			gs.pts += 200; float_pts(200)

# ---------- interactables ----------
func near(p: Vector3, r: float, lvl: int) -> bool:
	var dx := p.x - pos.x
	var dz := p.z - pos.z
	return dx * dx + dz * dz < r * r and abs((FL if lvl == 1 else 0.0) - feet) < 1.2

func has_gun(k: String) -> bool:
	for g in gs.guns:
		if g.k == k: return true
	return false

func give_gun(k: String) -> void:
	if gs.guns.size() < 2:
		gs.guns.append(mk(k)); gs.cur = 1
	else:
		gs.guns[gs.cur] = mk(k)
	style_vm()

func wall_buy(k: String, price: int) -> void:
	for g in gs.guns:
		if g.k == k:
			var c := int(round(price / 2.0))
			if gs.pts < c: play("deny"); return
			gs.pts -= c; g.res = st(g).res; g.mag = st(g).mag; play("buy")
			return
	if gs.pts < price: play("deny"); return
	gs.pts -= price
	give_gun(k)
	play("buy")

func spend(n: int) -> bool:
	if gs.pts < n:
		play("deny"); return false
	gs.pts -= n
	return true

# Each interactable: position, radius, level, prompt text and what happens on use.
func act_list() -> Array:
	var out := []
	out.append({"p": A(372, 1430), "r": 1.4, "l": 0, "txt": "Buy SMG ammo [500]" if has_gun("smg") else "Buy SMG [1000]", "go": func(): wall_buy("smg", 1000)})
	out.append({"p": A(475, 1600), "r": 1.3, "l": 0, "txt": "Buy rifle ammo [600]" if has_gun("rifle") else "Buy rifle [1200]", "go": func(): wall_buy("rifle", 1200)})
	out.append({"p": A(U(400), V(1720)), "r": 1.4, "l": 1, "txt": "Buy shotgun ammo [750]" if has_gun("shotgun") else "Buy shotgun [1500]", "go": func(): wall_buy("shotgun", 1500)})
	if not stairs_open:
		out.append({"p": A(400, 1690), "r": 1.5, "l": 0, "txt": "Clear the stairs [750]", "go": func():
			if not spend(750): return
			stairs_open = true; play("buy"); play("stairs")
			for d in debris: show_solid(d, false)
			say("Upstairs is open")})
	if not gs.tough:
		out.append({"p": A(600, 1310), "r": 1.6, "l": 0, "txt": "Drink Tough Brew [2500]", "go": func():
			if not spend(2500): return
			gs.tough = true; gs.maxhp = 250.0; gs.hp = 250.0; play("buy"); say("Tough Brew: you can take more hits")})
	if not gs.quick:
		out.append({"p": A(505, 1645), "r": 1.4, "l": 1, "txt": "Drink Quick Hands [3000]", "go": func():
			if not spend(3000): return
			gs.quick = true; play("buy"); say("Quick Hands: faster reloads")})
	if not gs.guns[gs.cur].up:
		out.append({"p": A(505, 1830), "r": 1.6, "l": 1, "txt": "Upgrade your " + W[gs.guns[gs.cur].k].n + " [5000]", "go": func():
			if not spend(5000): return
			var g: Dictionary = gs.guns[gs.cur]
			g.up = true; g.mag = st(g).mag; g.res = st(g).res
			style_vm(); play("power"); say("Weapon upgraded")})
	var ct := ""
	if crate_state == "idle": ct = "Open the mystery crate [950]"
	elif crate_state == "ready": ct = "Take the " + W[crate_k].n
	out.append({"p": A(620, 1590), "r": 1.5, "l": 0, "txt": ct, "go": func():
		if crate_state == "idle":
			if not spend(950): return
			crate_state = "spin"; crate_t = 0.0; crate_gun.visible = true; crate_lid.position.y = 1.5; play("box")
		elif crate_state == "ready":
			give_gun(crate_k); play("buy"); crate_state = "idle"; crate_gun.visible = false; crate_lid.position.y = 1.26})
	return out

# ================= PER FRAME =================
var bfs_t := 0.0
var fl_t := 0.0
var orbit := 0.0

func _physics_process(dt: float) -> void:
	space = get_world_3d().direct_space_state
	if not gs.started:
		orbit += dt * 0.08
		var c := Vector3(X(505), 1.5, Z(1400))
		cam.position = c + Vector3(sin(orbit) * 17.0, 12.0, cos(orbit) * 17.0)
		cam.look_at(c)
		return
	if gs.alive: walk_step(dt)
	shake = max(0.0, shake - dt * 1.6)
	cam.h_offset = (randf() - 0.5) * shake * 0.12
	cam.v_offset = (randf() - 0.5) * shake * 0.12
	vm_cam.global_transform = cam.global_transform
	game_step(dt)

func game_step(dt: float) -> void:
	if msg_t > 0:
		msg_t -= dt
		if msg_t <= 0: hud.msg.modulate.a = 0.0
	hit_t -= dt
	hud.cross.hit = max(0.0, hit_t)
	var moving_now: float = Vector2(pos.x - last_p.x, pos.z - last_p.z).length() / max(dt, 1e-3)
	hud.cross.spread = lerp(hud.cross.spread, clamp(kick * 0.8 + moving_now * 0.12, 0.0, 1.0), min(1.0, dt * 12))
	hud.cross.queue_redraw()
	fl_t -= dt
	if fl_t <= 0:
		flick.light_energy = 0.15 if randf() < 0.15 else 1.3
		fl_t = 0.05 + randf() * 0.4
	# viewmodel placement and animation
	kick = max(0.0, kick - dt * 7)
	var vs := vsize()
	var asp := vs.x / vs.y
	vm_cam.fov = 72.0 if asp < 1 else 55.0
	if asp < 1:
		cam.keep_aspect = Camera3D.KEEP_WIDTH; cam.fov = 82.0
	else:
		cam.keep_aspect = Camera3D.KEEP_HEIGHT; cam.fov = 75.0
	var rear: float = gun_m.get_meta("rear") if gun_m else 0.1
	var d: float = max(0.4, rear + 0.16)
	var hh := tan(deg_to_rad(vm_cam.fov) / 2) * d
	var hw := hh * asp
	VB = Vector3(max(0.05, hw * 0.45), -hh * 0.42, -d)
	if gun_m: flash.position = (gun_m.get_meta("muzzle") as Vector3) + VB
	var mv: float = Vector2(pos.x - last_p.x, pos.z - last_p.z).length() / max(dt, 1e-3)
	last_p = pos
	if mv > 0.3 and mv < 8:
		bob += dt * mv * 5.5
		step_d += mv * dt
		if step_d > (0.75 if mv < 2.5 else 0.95):
			step_d = 0.0
			play("step" + str(randi() % 3))
	sway = sway.lerp(Vector2(clamp(wrapf(yaw - last_yaw, -PI, PI) * 2.5, -0.06, 0.06), clamp((pitch - last_pitch) * 2.5, -0.06, 0.06)), min(1.0, dt * 10))
	last_yaw = yaw; last_pitch = pitch
	var kz: float = KICK[gs.guns[gs.cur].k]
	vm.position = Vector3(VB.x + sin(bob) * 0.008 - sway.x * 0.25, VB.y + abs(cos(bob)) * 0.008 + sin(Time.get_ticks_msec() / 600.0) * 0.002 - sway.y * 0.25, VB.z + kick * kz)
	vm.rotation = Vector3(kick * kz * 3 + sway.y, sway.x, 0)
	if gun_m:
		var parts: Dictionary = gun_m.get_meta("parts")
		if parts.has("slide"): parts.slide.position.z = -0.06 + kick * 0.03
		if parts.has("pump"):
			var p := sin(min(1.0, max(0.0, 1.0 - gs.fireT / 0.85)) * PI) * 0.06 if gs.fireT > 0 else 0.0
			parts.pump.position.z = -0.3 + p
			if parts.has("lhand"): parts.lhand.position.z = -0.3 + p
	if not gs.alive:
		up_hud(); return
	gs.fireT -= dt; gs.knifeT -= dt
	gs.insta = max(0.0, gs.insta - dt); gs.dbl = max(0.0, gs.dbl - dt)
	if gs.rlT > 0:
		gs.rlT -= dt
		var rr: float = st(gs.guns[gs.cur]).rl * (0.5 if gs.quick else 1.0)
		var ph: float = clamp(1.0 - gs.rlT / rr, 0.0, 1.0)
		var sn := sin(ph * PI)
		vm.rotation.x = -sn * 0.6; vm.rotation.z = sn * 0.35; vm.position.y = VB.y - sn * 0.06
		var parts: Dictionary = gun_m.get_meta("parts")
		if parts.has("mag"): parts.mag.visible = not (ph > 0.25 and ph < 0.55)
		if gs.rlT <= 0:
			if parts.has("mag"): parts.mag.visible = true
			var g: Dictionary = gs.guns[gs.cur]
			var n: int = min(st(g).mag - g.mag, g.res)
			g.mag += n; g.res -= n
	if gs.trig:
		var s := st(gs.guns[gs.cur])
		if fire() and not s.get("auto", false): gs.trig = false
	# health regen
	gs.hurtT += dt
	if gs.hurtT > 3.5: gs.hp = min(gs.maxhp, gs.hp + dt * 80)
	# interact
	var best = null
	for a in act_list():
		if a.txt != "" and near(a.p, a.r, a.l):
			best = a; break
	var rep = null
	for b in bars:
		if b.n < b.b.size() and near(b.pos, 1.9, 0) and (pos.z - b.lim) * b.side > 0:
			rep = b; break
	hud.prompt.text = ("Hold Use to rebuild the " + rep.name) if rep and not best else (best.txt if best else "")
	if gs.use and best: best.go.call()
	gs.use = false
	if rep and gs.useHeld:
		rep.repT += dt
		if rep.repT > 0.9:
			rep.repT = 0.0
			for m in rep.b:
				if not m.visible:
					show_solid(m, true); rep.n += 1; add_pts(10); play("board"); break
	# crate
	if crate_state == "spin":
		crate_t += dt
		crate_gun.position.y = 1.4 + crate_t * 0.08
		var ks := ["smg", "rifle", "shotgun", "lmg", "blaster"]
		crate_k = ks[int(crate_t * 8) % 5]
		set_crate_gun(crate_k)
		if crate_t > 4:
			var pool := []
			for k in ["smg", "rifle", "shotgun", "lmg", "smg", "rifle", "shotgun", "lmg", "blaster"]:
				if not has_gun(k): pool.append(k)
			crate_k = pool[randi() % pool.size()] if pool.size() > 0 else "lmg"
			set_crate_gun(crate_k)
			crate_state = "ready"; crate_t = 0.0
	elif crate_state == "ready":
		crate_t += dt
		if crate_t > 8:
			crate_state = "idle"; crate_gun.visible = false; crate_lid.position.y = 1.26
	# power-ups
	for i in range(pws.size() - 1, -1, -1):
		var p: Dictionary = pws[i]
		p.t -= dt
		p.node.position.y += sin(Time.get_ticks_msec() / 250.0) * 0.002
		var got: bool = p.node.position.distance_to(Vector3(pos.x, feet + 1, pos.z)) < 1.1
		if p.t <= 0 or got:
			if got: take_power(p.k)
			p.node.queue_free()
			pws.remove_at(i)
	# rounds and spawning
	var alive := 0
	for z in zs:
		if not z.dead: alive += 1
	if gs.toSpawn > 0:
		gs.spawnT -= dt
		if gs.spawnT <= 0 and alive < 14:
			spawn_z(); gs.toSpawn -= 1
			gs.spawnT = max(0.6, 2.2 - gs.round * 0.12)
	elif alive == 0 and gs.round > 0:
		gs.breakT += dt
		if gs.breakT > 8:
			gs.breakT = 0.0; next_round()
	# zombie AI
	bfs_t -= dt
	if bfs_t <= 0:
		bfs(); bfs_t = 0.4
	var pp := Vector3(pos.x, feet, pos.z)
	var now := Time.get_ticks_msec()
	for i in range(zs.size() - 1, -1, -1):
		var z: Zom = zs[i]
		var g := z.g
		if z.flashT > 0:
			z.flashT -= dt
			if z.flashT <= 0:
				for m in z.mats: m.emission_enabled = false
		if z.dead:
			z.deadT += dt
			g.rotation.x = max(-PI / 2, -z.deadT * 5)
			if z.deadT > 1.2: g.position.y -= dt * 0.6
			if z.deadT > 3:
				g.queue_free(); zs.remove_at(i)
			continue
		if z.rise > 0:
			z.rise -= dt / 1.4
			g.position.y = z.riseY - 1.7 * max(0.0, z.rise)
			z.la.rotation.x = -2.2 + sin(now / 150.0) * 0.3; z.ra.rotation.x = -2.0 - sin(now / 150.0) * 0.3
			continue
		z.tp.rotation.z = lerp(z.tp.rotation.z, 0.0, min(1.0, dt * 8))
		z.growlT -= dt
		if z.growlT <= 0:
			z.growlT = 4 + randf() * 8
			if g.position.distance_to(pp) < 10: play("groan" + str(randi() % 4))
		var same: bool = abs(g.position.y - feet) < 0.9
		var dP := Vector2(pos.x - g.position.x, pos.z - g.position.z).length()
		z.losT -= dt
		if z.losT <= 0:
			z.losT = 0.3; z.los = false
			if same and dP < 14:
				var o := g.position + Vector3(0, 1.2, 0)
				z.los = ray(o, Vector3(pos.x, o.y, pos.z)).is_empty()
		var target = null
		var moving := true
		if z.los and same and z.inside:
			z.direct = true
			target = pp
			if dP < 0.8:
				moving = false
				z.atkT -= dt
				z.ra.rotation.x = -0.6 + sin(now / 90.0) * 0.3; z.la.rotation.x = z.ra.rotation.x
				if z.atkT <= 0:
					z.atkT = 1.1; hit_player()
		else:
			if z.direct:
				z.direct = false
				var nn := nearest_node(g.position, g.position.y)
				if nn != "": z.node = nn
			var n: Dictionary = N[z.node]
			var dn := Vector2(n.p.x - g.position.x, n.p.z - g.position.z).length()
			if dn < 0.35:
				var nx := ""
				var bd: float = dist.get(z.node, 1e9)
				for b in n.nb:
					if not edge_open(z.node, b): continue
					var dd: float = dist.get(b, 1e9)
					if dd < bd:
						bd = dd; nx = b
				if nx != "":
					var bar = null
					for b in bars:
						if b.from == z.node and b.to == nx: bar = b
					if bar and bar.n > 0:
						moving = false
						z.ra.rotation.x = -1 + sin(now / 120.0) * 0.4; z.la.rotation.x = z.ra.rotation.x
						bar.tearT += dt
						if bar.tearT > 1.4:
							bar.tearT = 0.0
							for j in range(bar.b.size() - 1, -1, -1):
								if bar.b[j].visible:
									show_solid(bar.b[j], false); bar.n -= 1; play("board"); break
					else:
						if bar or nx in INS: z.inside = true
						z.node = nx
				else: moving = false
			target = N[z.node].p
		if moving and target != null:
			var dx: float = target.x - g.position.x
			var dz: float = target.z - g.position.z
			var l: float = max(Vector2(dx, dz).length(), 1e-4)
			var sx := 0.0
			var sz := 0.0
			for o in zs:
				if o == z or o.dead: continue
				var ox: float = g.position.x - o.g.position.x
				var oz: float = g.position.z - o.g.position.z
				var ol := ox * ox + oz * oz
				if ol < 0.25 and ol > 1e-4:
					sx += ox / ol * 0.02; sz += oz / ol * 0.02
			var spd := z.sp * dt
			g.position.x += dx / l * spd + sx
			g.position.z += dz / l * spd + sz
			g.rotation.y = atan2(dx, dz)
			z.t += dt * z.sp * 4.5
			z.lp.rotation.x = sin(z.t) * 0.6; z.rp.rotation.x = -sin(z.t) * 0.6
			if not (z.los and dP < 0.8):
				z.la.rotation.x = -0.15 + sin(z.t * 0.5) * 0.1; z.ra.rotation.x = z.la.rotation.x
		var fy := z_floor(g.position.x, g.position.y, g.position.z)
		g.position.y += (fy - g.position.y) * min(1.0, dt * 10)
	up_hud()
	if auto_on: autotest(dt)


# ---------- automated check used in headless testing ----------
var auto_on := false
func is_auto() -> bool:
	auto_on = "--autotest" in OS.get_cmdline_user_args() or (OS.has_feature("web") and str(JavaScriptBridge.eval("location.hash")) == "#autotest")
	return auto_on
var at_t := 0.0
var at_log := 0.0
func autotest(dt: float) -> void:
	at_t += dt
	if "--soak" in OS.get_cmdline_user_args():
		gs.hp = 1e9; gs.maxhp = 1e9
		for g in gs.guns: g.res = 999
	at_log += dt
	# aim at the nearest live zombie and fire, so the round loop is exercised
	var best: Zom = null
	var bd := 1e9
	for z in zs:
		if z.dead: continue
		var d: float = z.g.position.distance_to(pos)
		if d < bd and abs(z.g.position.y - feet) < 1.0:
			bd = d; best = z
	if best and bd < 9:
		var to := best.g.position + Vector3(0, 1.3, 0) - cam.global_position
		yaw = atan2(-to.x, -to.z)
		pitch = atan2(to.y, Vector2(to.x, to.z).length())
		gs.trig = true
	else:
		gs.trig = false
	if at_log > (60 if "--soak" in OS.get_cmdline_user_args() else 5):
		at_log = 0
		var inside := 0
		for z in zs: if z.inside and not z.dead: inside += 1
		var bn := []
		for b in bars: bn.append(b.n)
		print("t=%d round=%d pts=%d hp=%d kills=%d zombies=%d inside=%d boards=%s ammo=%d/%d feet=%.2f" % [at_t, gs.round, gs.pts, gs.hp, gs.kills, zs.size(), inside, str(bn), gs.guns[gs.cur].mag, gs.guns[gs.cur].res, feet])


# ---------- scripted scenario test: walks the house and uses everything ----------
var scen_fail := 0
func check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	if not ok: scen_fail += 1

func frames(n: int) -> void:
	for i in n: await get_tree().physics_frame

func walk_to(node_id: String, timeout := 12.0) -> bool:
	var t := 0.0
	var tp: Vector3 = N[node_id].p
	print("  walk ", node_id, " at ", Time.get_ticks_msec())
	while t < timeout:
		var d := Vector2(tp.x - pos.x, tp.z - pos.z)
		if d.length() < 0.3: jy = 0.0; return true
		yaw = atan2(-d.x, -d.y)
		jy = -1.0 if d.length() > 0.8 else -0.6
		await get_tree().physics_frame
		t += 1.0 / 60.0
	jy = 0.0
	print("  stuck near ", pos, " feet ", feet, " heading to ", node_id)
	return false

func walk_pt(px: float, pz: float, timeout := 10.0) -> bool:
	var id := "_tmp"
	N[id] = {"id": id, "p": Vector3(X(px), feet, Z(pz)), "nb": []}
	var ok := await walk_to(id, timeout)
	N.erase(id)
	return ok

func walk_route(ids: Array) -> bool:
	for id in ids:
		if not await walk_to(id): return false
	return true

func use_at(p: Vector3, lvl: int) -> void:
	pos = Vector3(p.x, 0, p.z); feet = FL if lvl == 1 else 0.0
	var f := floor_at(pos.x, pos.z)
	if f != INF: feet = f
	await frames(2)
	gs.use = true
	await frames(2)

func run_scenario() -> void:
	start_game()
	if "--reachmap" in OS.get_cmdline_user_args():
		stairs_open = true
		for d in debris: show_solid(d, false)
		await reach_test()
		get_tree().quit()
		return
	gs.toSpawn = 0
	gs.breakT = -1e9
	gs.hp = 1e9; gs.maxhp = 1e9
	gs.pts = 100000
	await frames(5)
	# blocked stairs, then everything reachable on foot
	check(not (await reach_test()).has("b1"), "upstairs is sealed off before the stairs are cleared")
	# wall buys and perks
	await use_at(A(372, 1430), 0); check(has_gun("smg"), "buy SMG")
	await use_at(A(475, 1600), 0); check(has_gun("rifle"), "buy rifle (replaces current gun)")
	await use_at(A(600, 1310), 0); check(gs.tough and gs.maxhp == 250.0, "Tough Brew")
	await use_at(A(400, 1690), 0); check(stairs_open, "clear the stairs")
	var reach := await reach_test()
	for id in ["k_a", "k_b", "e_top", "e_r", "fr_in", "lobby", "dr_in", "dr_s", "h_top", "h_b", "h_front", "fd_in", "lv", "lv_r", "bay_in",
			"st_t", "u_x", "b2", "bath", "ext_land"]:
		check(reach.has(id), "player can walk to " + id)
	pos = N.st_b.p; feet = 0.0
	await frames(2)
	check(await walk_route(["st_b", "st_t"]), "climb the stairs")
	await walk_pt(380, 1440)
	await frames(30)
	check(abs(feet - FL) < 0.1, "upstairs floor height (feet %.2f)" % feet)
	check(await walk_pt(380, 1440) and await walk_pt(414, 1442) and await walk_pt(414, 1500) and await walk_route(["u_hall", "u_s"]), "player walks from the landing along the upstairs hall")
	check(await walk_route(["m_door", "m"]), "player walks into the master bedroom")
	check(await walk_route(["m_door", "u_s", "off_door", "off"]), "player walks into the office")
	check(await walk_route(["off_door", "u_s", "u_hall", "b1_door", "b1"]), "player walks into bedroom 1")
	check(abs(feet - FL) < 0.1, "still upstairs after the tour (feet %.2f)" % feet)
	await use_at(A(505, 1645), 1); check(gs.quick, "Quick Hands")
	await use_at(A(U(400), V(1720)), 1); check(has_gun("shotgun"), "buy shotgun upstairs")
	await use_at(A(505, 1830), 1); check(gs.guns[gs.cur].up, "upgrade station")
	# down the stairs again
	pos = N.u_x.p; feet = FL
	await frames(2)
	check(await walk_route(["st_t", "st_b", "h_b"]), "walk back down the stairs")
	check(abs(feet) < 0.1, "back on the ground floor (feet %.2f)" % feet)
	# mystery crate
	await use_at(A(620, 1590), 0)
	check(crate_state == "spin", "crate opens")
	await frames(270)
	check(crate_state == "ready", "crate offers a gun (%s)" % crate_k)
	var k := crate_k
	gs.use = true
	await frames(2)
	check(has_gun(k), "take the crate gun")
	# every gun shoots and damages a zombie
	for gk in ["pistol", "smg", "rifle", "shotgun", "lmg", "blaster"]:
		gs.guns = [mk(gk)]; gs.cur = 0; style_vm()
		gs.fireT = 0.0; gs.rlT = 0.0
		pos = N.k_b.p; feet = -0.36
		await frames(2)
		spawn_z()
		var z: Zom = zs[-1]
		z.g.position = N.k_b.p + Vector3(0, -0.36, -2.0)
		z.rise = 0.0; z.riseY = z.g.position.y
		z.sp = 0.0
		z.hp = 100000
		yaw = 0.0; pitch = -0.2
		await frames(3)
		var hp0 := z.hp
		gs.trig = true
		await frames(6)
		gs.trig = false
		check(z.hp < hp0, "%s hits a zombie (damage %d)" % [gk, hp0 - z.hp])
		z.hp = 0; kill_z(z, "body")
		await frames(4)
	# reload refills the magazine
	gs.guns = [mk("rifle")]; gs.cur = 0; style_vm()
	gs.guns[0].mag = 2
	reload()
	await frames(150)
	check(gs.guns[0].mag == 20 and gs.guns[0].res == 122, "reload (%d / %d)" % [gs.guns[0].mag, gs.guns[0].res])
	# power-ups
	for pk in PWD:
		take_power(pk)
	check(gs.insta > 0 and gs.dbl > 0, "power-ups apply")
	# zombies find the player upstairs
	gs.insta = 0; gs.dbl = 0
	gs.guns = [mk("pistol")]; gs.cur = 0; style_vm()
	pos = N.b1.p; feet = FL; gs.hp = 1e9; gs.maxhp = 1e9
	for i in 3: spawn_z()
	var hit0: float = gs.hp
	await frames(60 * 90)
	check(gs.hp < hit0, "zombies reach the player upstairs")
	print("SCENARIO DONE, failures: ", scen_fail)
	get_tree().quit()


func floormap() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	space = get_world_3d().direct_space_state
	for lvl in [0, 1]:
		print("LEVEL ", lvl)
		var y0 := (FL + 0.3) if lvl == 1 else 0.3
		var zpx := 1000.0
		while zpx <= 2000.0:
			var row := ""
			var xpx := 330.0
			while xpx <= 680.0:
				var h := ray(Vector3(X(xpx), y0, Z(zpx)), Vector3(X(xpx), y0 - 9, Z(zpx)))
				var c := " "
				if not h.is_empty():
					var fy: float = h.position.y
					if lvl == 1: c = "#" if abs(fy - FL) < 0.12 else ("o" if fy > FL else ("_" if fy < 0.5 else "s"))
					else: c = "#" if abs(fy) < 0.06 else ("k" if abs(fy + 0.36) < 0.06 else ("o" if fy > 0.06 else "s"))
				# mark nav nodes
				for id in N:
					var np: Vector3 = N[id].p
					if abs(np.x - X(xpx)) < 0.08 and abs(np.z - Z(zpx)) < 0.08 and ((lvl == 1) == (np.y > 1)): c = "*"
				row += c
				xpx += 6.0
			print("%4d " % zpx, row)
			zpx += 12.0
	get_tree().quit()


# Builds a grid of places the player could stand (same clearance checks as walking) and
# flood-fills from the kitchen. Returns the set of nav nodes whose spot is reachable.
func reach_test() -> Dictionary:
	var t0 := Time.get_ticks_msec()
	await get_tree().physics_frame
	space = get_world_3d().direct_space_state
	const CELL := 0.15
	var cells := {}
	var x0 := X(330); var x1 := X(680); var z0 := Z(1000); var z1 := Z(2000)
	var nx := int((x1 - x0) / CELL); var nz := int((z1 - z0) / CELL)
	for ix in nx:
		for iz in nz:
			var x := x0 + ix * CELL; var z := z0 + iz * CELL
			for top in [FL + 0.3, 0.3]:
				var h := ray(Vector3(x, top, z), Vector3(x, top - 4.0, z))
				if h.is_empty(): continue
				var fy: float = h.position.y
				if top > 1 and fy < 1.2 and fy > 0.2: pass
				var key := "%d,%d,%d" % [ix, iz, int(round(fy * 10))]
				if cells.has(key): continue
				# clearance: no wall within the player's radius at body heights
				var ok := true
				for hh in [0.5, 1.3, 1.75]:
					for a in 8:
						var d := Vector3(cos(a * PI / 4), 0, sin(a * PI / 4))
						var o := Vector3(x, fy + hh, z)
						if not ray(o, o + d * (R - 0.05)).is_empty(): ok = false; break
					if not ok: break
				if ok: cells[key] = Vector4(ix, iz, fy, 0)
	# index by column for neighbour lookup
	var col := {}
	for k in cells:
		var c: Vector4 = cells[k]
		var ck := "%d,%d" % [c.x, c.y]
		if not col.has(ck): col[ck] = []
		col[ck].append(k)
	var start := ""
	var sp: Vector3 = N.k_b.p
	var bd := 1e9
	for k in cells:
		var c: Vector4 = cells[k]
		var d: float = Vector2(x0 + c.x * CELL - sp.x, z0 + c.y * CELL - sp.z).length() + abs(c.z - sp.y + 0.36)
		if d < bd: bd = d; start = k
	var seen := {start: true}
	var q := [start]
	while q.size() > 0:
		var k: String = q.pop_back()
		var c: Vector4 = cells[k]
		for dd in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var ck := "%d,%d" % [c.x + dd.x, c.y + dd.y]
			if not col.has(ck): continue
			for k2 in col[ck]:
				if seen.has(k2): continue
				var c2: Vector4 = cells[k2]
				if abs(c2.z - c.z) > STEP: continue
				var o := Vector3(x0 + c.x * CELL, max(c.z, c2.z) + 0.22, z0 + c.y * CELL)
				if not ray(o, o + Vector3(dd.x, 0, dd.y) * CELL).is_empty(): continue
				seen[k2] = true
				q.append(k2)
	if "--reachmap" in OS.get_cmdline_user_args():
		for iz in range(int((Z(1440) - z0) / CELL), int((Z(1900) - z0) / CELL)):
			var row := ""
			for ix in nx:
				var ch := " "
				var ck := "%d,%d" % [ix, iz]
				if col.has(ck):
					for k in col[ck]:
						var c: Vector4 = cells[k]
						if c.z > 1.5:
							ch = "#" if seen.has(k) else "."
				else:
					# show columns with no standable upstairs cell
					ch = "x"
				for id in N:
					var np: Vector3 = N[id].p
					if np.y > 1 and abs(np.x - (x0 + ix * CELL)) < CELL * 0.5 and abs(np.z - (z0 + iz * CELL)) < CELL * 0.5: ch = "*"
				row += ch
			print("%5.0f " % (1000 + (z0 + iz * CELL) / S + 460 - 1000 + 1000 - 1000), row)
	var out := {}
	for id in N:
		var np: Vector3 = N[id].p
		var best := 1e9
		for k in seen:
			var c: Vector4 = cells[k]
			var d: float = Vector2(x0 + c.x * CELL - np.x, z0 + c.y * CELL - np.z).length()
			if abs(c.z - np.y) < 0.8 and d < best: best = d
		if best < 0.6: out[id] = true
	print("  reachable cells: ", seen.size(), " of ", cells.size(), " in ", Time.get_ticks_msec() - t0, " ms")
	return out


# staged views for checking how things look
func showcase(h: String) -> void:
	start_game()
	gs.toSpawn = 0; gs.breakT = -1e9; gs.hp = 1e9; gs.maxhp = 1e9
	await frames(3)
	if h.begins_with("#show2"):
		pos = N.yard.p + Vector3(0, 0, 0.6); yaw = 0.0
	else:
		pos = N.k_b.p; yaw = PI
	feet = floor_at(pos.x, pos.z)
	for i in 3:
		spawn_z()
		var z: Zom = zs[-1]
		var fwd := Vector3(-sin(yaw), 0, -cos(yaw))
		var side := Vector3(cos(yaw), 0, -sin(yaw))
		z.g.position = pos + fwd * (2.2 + i * 1.3) + side * ((i - 1) * 0.8)
		z.riseY = floor_at(z.g.position.x, z.g.position.z)
		if z.riseY == INF: z.riseY = feet
		z.rise = 0.35 if i == 2 else 0.0
		z.g.position.y = z.riseY
		z.sp = 0.0
		z.g.rotation.y = yaw
	if h.begins_with("#show3"):
		gs.guns = [mk("shotgun")]; gs.cur = 0; style_vm()
	await frames(60)
	gs.trig = true


func ceilprobe() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	space = get_world_3d().direct_space_state
	var box := AABB(Vector3(X(355), FL - 0.6, Z(1420)), Vector3(X(440) - X(355), 2.0, Z(1520) - Z(1420)))
	for mi in find_children("C_*", "MeshInstance3D", true, false):
		var ab: AABB = mi.global_transform * mi.get_aabb()
		if ab.intersects(box):
			print("OBJ %s x %.0f-%.0f  z %.0f-%.0f  y %.2f-%.2f" % [mi.name, ab.position.x / S + 505, ab.end.x / S + 505, ab.position.z / S + 1460, ab.end.z / S + 1460, ab.position.y, ab.end.y])
	for zz in range(1430, 1500, 6):
		var line := ""
		for xx in range(360, 436, 6):
			var h := ray(Vector3(X(xx), FL + 0.3, Z(zz)), Vector3(X(xx), FL - 2, Z(zz)))
			line += ("%4.2f " % h.position.y) if not h.is_empty() else " --- "
		print("FLR %d %s" % [zz, line])
	var ff := floor_at(0, 0)
	for xx in [400, 410, 420, 430]:
		var line := ""
		for zz in range(1440, 1520, 6):
			feet = FL
			var f := floor_at(X(xx), Z(zz))
			line += "%.2f " % f
		print(xx, ": ", line)
	for pt in [[425, 1300, 1.0], [450, 1200, 1.0], [540, 1100, 1.0], [600, 1600, 1.0], [400, 1750, 1.0], [420, 1600, FL + 1.0], [470, 1360, FL + 1.0]]:
		var o := Vector3(X(pt[0]), pt[2], Z(pt[1]))
		var h := ray(o, o + Vector3(0, 6, 0))
		if h.is_empty(): print(pt, " nothing above"); continue
		var mi: Node = h.collider.get_parent()
		var mat: Material = mi.get_active_material(0) if mi is MeshInstance3D else null
		print(pt, " hit y=%.2f n=%s mesh=%s cull=%s" % [h.position.y, h.normal, mi.name, (mat as BaseMaterial3D).cull_mode if mat else -1])
	get_tree().quit()
