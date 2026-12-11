class_name World
extends Node3D
## Builds one explorable map (city, tower or rooftop) entirely from code.

class Batch:
	## Groups many copies of a mesh into one MultiMesh draw call.
	var groups := {}

	func add(mesh: Mesh, color: Color, pos: Vector3, rot := Vector3.ZERO, scl := Vector3.ONE, emit := 0.0) -> void:
		var key := "%d|%.2f" % [mesh.get_instance_id(), emit]
		if not groups.has(key):
			groups[key] = {"mesh": mesh, "emit": emit, "x": [], "c": []}
		var r := rot * (PI / 180.0)
		var b := Basis.from_euler(r) * Basis.from_scale(scl)
		groups[key]["x"].append(Transform3D(b, pos))
		groups[key]["c"].append(color)

	## Adds a mesh drawn with its own material (foliage, etc.).
	func add_mat(mesh: Mesh, mat: Material, xf: Transform3D, color := Color.WHITE) -> void:
		var key := "m|%d|%d" % [mesh.get_instance_id(), mat.get_instance_id()]
		if not groups.has(key):
			groups[key] = {"mesh": mesh, "emit": 0.0, "x": [], "c": [], "mat": mat}
		groups[key]["x"].append(xf)
		groups[key]["c"].append(color)

	## Adds a KayKit prop (see Kit). `variant` recolors leaves ("blossom") or tints ("#ffd0e0").
	func add_kit(path: String, pos: Vector3, rot_y := 0.0, s := 1.0, variant := "", color := Color.WHITE) -> void:
		var base := Transform3D(Basis.from_euler(Vector3(0, deg_to_rad(rot_y), 0)).scaled(Vector3.ONE * s), pos)
		for p in Kit.parts(path):
			var mesh: Mesh = p[0]
			var key := "kit|%d|%s" % [mesh.get_instance_id(), variant]
			if not groups.has(key):
				groups[key] = {"mesh": mesh, "emit": 0.0, "x": [], "c": [], "mat": Kit.mat(Kit.texture_of(mesh), variant)}
			groups[key]["x"].append(base * (p[1] as Transform3D))
			groups[key]["c"].append(color)

	func flush(parent: Node3D) -> void:
		for key in groups:
			var g: Dictionary = groups[key]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.mesh = g["mesh"]
			mm.instance_count = g["x"].size()
			for i in mm.instance_count:
				mm.set_instance_transform(i, g["x"][i])
				mm.set_instance_color(i, g["c"][i])
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			mmi.material_override = g["mat"] if g.has("mat") else Art.mat(Color.WHITE, g["emit"])
			parent.add_child(mmi)
		groups.clear()


var map_id := ""
var interactables: Array = [] # {id, pos, radius, prompt, auto}
var npcs := {} # id -> ModelAnim
var critter_spawns: Array = [] # {id, pos, area, uid}
var spawns := {}
var cam_min := Vector2(-10, -10)
var cam_max := Vector2(10, 10)
var cam_zoom := 1.0 # scales the camera distance (interiors sit closer)
var env := {}
var markers := {} # interactable id -> Label3D "!"

var batch := Batch.new()
var _floaters: Array = [] # [node, base_y, phase, amp]
var _spinners: Array = [] # [node, speed_deg]
var _tram: Node3D
var _t := 0.0


func build(id: String) -> void:
	map_id = id
	match id:
		"city": _build_city()
		"tower": _build_tower()
		"roof": _build_roof()
		"home_in": _build_home_in()
		"cafe_in": _build_cafe_in()
		"library_in": _build_library_in()
		"boutique_in": _build_boutique_in()
	_texture_surfaces(self)
	batch.flush(self)


## Gives big plain walls a painted plaster or brick texture and roofs
## storybook shingles, keeping each part's pastel color.
func _texture_surfaces(root: Node) -> void:
	for c in root.get_children():
		if c is ModelAnim:
			continue
		if c is MeshInstance3D:
			_texture_part(c as MeshInstance3D)
		if c.get_child_count() > 0:
			_texture_surfaces(c)


func _texture_part(mi: MeshInstance3D) -> void:
	var mat := mi.material_override as ShaderMaterial
	if mat == null or mat.shader != Art.shader("toon"):
		return
	var emit = mat.get_shader_parameter("emission_energy")
	if emit != null and float(emit) > 0.0:
		return
	var col = mat.get_shader_parameter("albedo")
	if col == null or (col as Color).a < 0.99:
		return
	var sc := mi.global_transform.basis.get_scale()
	if mi.mesh is PrismMesh:
		mi.material_override = Art.mat_surf(col, "shingles", 1.8)
	elif mi.mesh is BoxMesh:
		var sz: Vector3 = (mi.mesh as BoxMesh).size * sc
		if sz.y >= 2.2 and maxf(sz.x, sz.z) >= 2.0:
			var brick := map_id in ["tower", "roof"] or sz.y >= 6.0
			mi.material_override = Art.mat_surf(col, "brick" if brick else "plaster", 2.0 if brick else 3.0)
	elif mi.mesh is CylinderMesh:
		var cm := mi.mesh as CylinderMesh
		if cm.top_radius < cm.bottom_radius * 0.5 and cm.bottom_radius * sc.x >= 1.2:
			# Cone roofs (gazebo, towers) get shingles too.
			mi.material_override = Art.mat_surf(col, "shingles", 1.6)
		elif cm.height * sc.y >= 3.0 and maxf(cm.top_radius, cm.bottom_radius) * sc.x >= 1.2:
			mi.material_override = Art.mat_surf(col, "brick", 2.0)


func _process(delta: float) -> void:
	_t += delta
	# Collected shards and the badge get freed, so drop stale entries first.
	_floaters = _floaters.filter(func(f): return is_instance_valid(f[0]))
	_spinners = _spinners.filter(func(s): return is_instance_valid(s[0]))
	for f in _floaters:
		f[0].position.y = f[1] + sin(_t * 1.4 + f[2]) * f[3]
	for s in _spinners:
		s[0].rotation_degrees.y += s[1] * delta
	if _tram:
		_tram.position.x += delta * 4.0
		if _tram.position.x > 40:
			_tram.position.x = -40
	for id in markers.keys():
		if not is_instance_valid(markers[id]):
			markers.erase(id)
			continue
		var m: Label3D = markers[id]
		m.position.y = m.get_meta("base_y") + sin(_t * 4.0) * 0.12


# ============================================================ helpers
func add_interactable(id: String, pos: Vector3, radius: float, prompt: String, auto := false) -> void:
	interactables.append({"id": id, "pos": pos, "radius": radius, "prompt": prompt, "auto": auto})


func add_npc(id: String, model: ModelAnim, pos: Vector3, rot_y: float, prompt: String, radius := 1.8) -> ModelAnim:
	model.position = pos
	model.rotation_degrees.y = rot_y
	add_child(model)
	if not (model is KayChar or model is Chibi):
		Art.outline(model, 0.022)
	npcs[id] = model
	add_interactable(id, pos, radius, prompt)
	Art.collider_round(self, 0.35, 1.2, pos)
	return model


func set_markers(ids: Array) -> void:
	for id in markers.keys():
		if not ids.has(id):
			markers[id].queue_free()
			markers.erase(id)
	for it in interactables:
		if ids.has(it["id"]) and not markers.has(it["id"]):
			var h := 2.6
			if npcs.has(it["id"]):
				h = npcs[it["id"]].height * npcs[it["id"]].scale.y + 0.6
			var l := Art.label3d(self, "!", it["pos"] + Vector3(0, h, 0), 110, Color("ffd36b"))
			l.set_meta("base_y", it["pos"].y + h)
			l.no_depth_test = true
			markers[it["id"]] = l


func floater(n: Node3D, amp := 0.2) -> void:
	_floaters.append([n, n.position.y, randf() * TAU, amp])


func spinner(n: Node3D, speed := 30.0) -> void:
	_spinners.append([n, speed])


## Animal-Crossing-style trees: a slightly bent trunk under a fluffy round
## canopy (or a tiered cedar), some with fruit. Drawn in batches.
const LEAF_GREENS := [Color("7fd46a"), Color("6cc85e"), Color("8bdc74"), Color("74cf7a")]
const FRUITS := [Color("ff5a5a"), Color("ffa040"), Color("ffb39a"), Color("b46ad8")]


func tree(pos: Vector3, blossom := false, s := 1.0) -> void:
	_tree_visual(pos, "blossom" if blossom else "", s)
	Art.collider_round(self, 0.45 * s, 2.0, pos)


func pine(pos: Vector3, s := 1.0) -> void:
	_tree_visual(pos, "cedar", s)
	Art.collider_round(self, 0.4 * s, 2.0, pos)


func _tree_visual(pos: Vector3, kind := "", s := 1.0) -> void:
	var h := absi(int(pos.x * 7.13 + pos.z * 13.7))
	var rot := float(h % 360)
	var basis := Basis.from_euler(Vector3(0, deg_to_rad(rot), 0))
	var trunk_col := Color("8f6248")
	if kind == "cedar":
		batch.add(Art.cyl(0.13, 0.2, 0.9), trunk_col, pos + Vector3(0, 0.45, 0) * s, Vector3.ZERO, Vector3.ONE * s)
		var cx := Transform3D(basis.scaled(Vector3.ONE * s * 1.05), pos + Vector3(0, 0.55, 0) * s)
		batch.add_mat(Art.cedar_mesh(), Art.foliage_mat(Color("4fb58c"), 0.03), cx, Color.WHITE.lerp(Color("c8ffe8"), float(h % 5) * 0.08))
		return
	# A trunk with a gentle lean and a little root flare.
	var lean := Vector3(float(h % 7 - 3) * 2.0, 0, float(h % 5 - 2) * 2.0)
	batch.add(Art.cyl(0.17, 0.25, 1.7), trunk_col, pos + Vector3(0, 0.85, 0) * s, lean, Vector3.ONE * s)
	batch.add(Art.cyl(0.25, 0.36, 0.25), trunk_col.darkened(0.08), pos + Vector3(0, 0.12, 0) * s, Vector3.ZERO, Vector3.ONE * s)
	var col: Color
	match kind:
		"blossom": col = Color("ffb6d3")
		"autumn": col = Color("ffb85a")
		_: col = LEAF_GREENS[h % LEAF_GREENS.size()]
	var top := pos + Vector3(lean.x * 0.012, 2.45, lean.z * 0.012) * s
	var cs := s * (1.05 + float(h % 3) * 0.08)
	batch.add_mat(Art.canopy_mesh(h % 4), Art.foliage_mat(col), Transform3D(basis.scaled(Vector3(cs, cs * 0.92, cs)), top))
	# Fruit on about a third of the green trees.
	if kind == "" and h % 3 == 0:
		var fruit: Color = FRUITS[(h / 3) % FRUITS.size()]
		for i in 4:
			var a := i * 1.7 + float(h % 10)
			var dp := Vector3(cos(a) * 0.95, -0.2 + (i % 2) * 0.35, sin(a) * 0.95).normalized() * 1.08 * cs
			batch.add(Art.sphere(0.13), fruit, top + dp, Vector3.ZERO, Vector3.ONE * s, 0.15)


## Round, flowering shrubs.
func bush(pos: Vector3, s := 1.0, flowers := true) -> void:
	var h := absi(int(pos.x * 3.7 + pos.z * 5.3))
	var xf := Transform3D(Basis.from_euler(Vector3(0, float(h % 360), 0)).scaled(Vector3(0.48, 0.4, 0.48) * s), pos + Vector3(0, 0.36, 0) * s)
	batch.add_mat(Art.canopy_mesh(4 + h % 2, 5), Art.foliage_mat(Color("6fcd66"), 0.02), xf)
	if flowers:
		var fc := [Color("ff8fb8"), Color("ffe27a"), Color("ffffff"), Color("c3a6ff")]
		for i in 6:
			var a := i * 1.05 + float(h % 7)
			var c: Color = fc[(i + h) % 4]
			var fp := pos + Vector3(cos(a) * 0.42, 0.52 + (i % 2) * 0.16, sin(a) * 0.36) * s
			batch.add(Art.sphere(0.075), c, fp, Vector3.ZERO, Vector3(1, 0.6, 1) * s, 0.1)
			batch.add(Art.sphere(0.03), Color("ffe27a"), fp + Vector3(0, 0.035, 0) * s, Vector3.ZERO, Vector3.ONE * s)


func flower_bed(center: Vector3, size: Vector2, count: int) -> void:
	var fc := [Color("ff8fb8"), Color("ffe27a"), Color("ffffff"), Color("c3a6ff"), Color("ff9f7a")]
	for i in count:
		var p := center + Vector3(randf_range(-size.x, size.x) / 2, 0, randf_range(-size.y, size.y) / 2)
		var h := randf_range(0.15, 0.35)
		batch.add(Art.cyl(0.015, 0.015, h), Color("5fae55"), p + Vector3(0, h / 2, 0))
		batch.add(Art.sphere(0.09), fc[i % fc.size()], p + Vector3(0, h, 0), Vector3.ZERO, Vector3(1, 0.7, 1))


func grass_tufts(center: Vector3, size: Vector2, count: int) -> void:
	for i in count:
		var p := center + Vector3(randf_range(-size.x, size.x) / 2, 0, randf_range(-size.y, size.y) / 2)
		batch.add(Art.cyl(0.0, 0.07, 0.3), Color("7fcf6f"), p + Vector3(0, 0.12, 0), Vector3(randf_range(-15, 15), 0, randf_range(-15, 15)))


func lamp(pos: Vector3, with_light := true, color := Color("ffd98a")) -> void:
	var rot := 90.0 if pos.x < 0 else -90.0
	batch.add_kit("city/streetlight", pos, rot, 3.4, "#c8b8f0")
	var head := pos + Basis.from_euler(Vector3(0, deg_to_rad(rot), 0)) * Vector3(-0.2 * 3.4, 3.0, 0)
	batch.add(Art.sphere(0.18), color, head, Vector3.ZERO, Vector3(1, 0.6, 1), 2.4)
	if with_light:
		Art.light(self, head + Vector3(0, -0.2, 0), color, 1.6, 6.5)
	Art.collider_round(self, 0.15, 2.0, pos)


func bench(pos: Vector3, rot_y := 0.0) -> void:
	batch.add_kit("city/bench", pos, rot_y, 4.0, "#ffe0f0")
	Art.collider(self, Vector3(1.6, 1, 0.6), pos + Vector3(0, 0.5, 0), rot_y)


func sign_board(pos: Vector3, text: String, color := Color("fff4e0"), size := 36, rot_y := 0.0) -> void:
	var n := Art.node(self, "Sign", pos)
	n.rotation_degrees.y = rot_y
	var w := 0.25 + text.length() * 0.16
	Art.part(n, Art.box(Vector3(w, 0.6, 0.08)), Color("8b5a3c"), Vector3.ZERO)
	Art.part(n, Art.box(Vector3(w - 0.12, 0.48, 0.1)), color, Vector3.ZERO)
	var l := Label3D.new()
	l.text = text
	l.font = Art.get_font()
	l.font_size = size
	l.modulate = Color("5a3a6a")
	l.outline_size = 0
	l.pixel_size = 0.006
	l.position = Vector3(0, 0, 0.07)
	n.add_child(l)


func shard(id: String, pos: Vector3) -> void:
	if Game.state["shards"].has(id):
		return
	var n := Art.node(self, "Shard_" + id, pos + Vector3(0, 0.9, 0))
	var crystal := Art.part(n, Art.sphere(0.22), Color("c9a6ff"), Vector3.ZERO, Vector3(0, 0, 45), Vector3(0.7, 1.4, 0.7), 2.0)
	crystal.name = "Crystal"
	Art.ambient(n, Vector3.ZERO, Vector3(0.4, 0.4, 0.4), Color("e0c8ff"), 8, "sparkle", 0.2, 1.2)
	Art.light(n, Vector3.ZERO, Color("c9a6ff"), 1.0, 3.0)
	floater(n, 0.15)
	spinner(n, 90)
	add_interactable("shard_" + id, pos, 1.1, "", true)


func invisible_wall(size: Vector3, pos: Vector3) -> void:
	Art.collider(self, size, pos)


func ground_plane(size: Vector2, mat: Material, y := 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = size
	mi.mesh = pm
	mi.material_override = mat
	mi.position.y = y
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


func slab(size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


func window_grid(center: Vector3, cols: int, rows: int, spacing: Vector2, face_z: float, colors: Array) -> void:
	for r in rows:
		for c in cols:
			var p := Vector3(center.x + (c - (cols - 1) / 2.0) * spacing.x, center.y + (r - (rows - 1) / 2.0) * spacing.y, face_z)
			var col: Color = colors[(r * 7 + c * 3) % colors.size()]
			batch.add(Art.box(Vector3(0.62, 0.8, 0.08)), Color("5a4a8a"), p)
			batch.add(Art.box(Vector3(0.5, 0.68, 0.1)), col, p + Vector3(0, 0, 0.01), Vector3.ZERO, Vector3.ONE, 1.4)


# ================================================================ CITY
func _build_city() -> void:
	env = {
		"top": Vector3(0.14, 0.11, 0.36), "mid": Vector3(0.5, 0.33, 0.66), "horizon": Vector3(1.0, 0.68, 0.66),
		"ambient": Color("c7b3f0"), "ambient_energy": 0.32, "sun_color": Color("ffd9c2"), "sun_energy": 0.8,
		"sun_rot": Vector3(-42, -35, 0), "fog": Color("d9b8e8"), "fog_density": 0.005,
	}
	cam_min = Vector2(-32, -29.5)
	cam_max = Vector2(32, 24)
	spawns = {"start": DOORS["home"] + Vector3(0, 0, 1.4), "home": DOORS["home"] + Vector3(0, 0, 1.4),
		"tower": DOORS["tower_door"] + Vector3(0, 0, 2.3), "cafe": DOORS["cafe"] + Vector3(0, 0, 1.3),
		"library": DOORS["library"] + Vector3(0, 0, 1.4), "boutique": DOORS["boutique"] + Vector3(0, 0, 1.4)}

	ground_plane(Vector2(220, 180), Art.ground_mat(Color("86cf78"), Color("68b86a"), 0, 1.3, Color(0.55, 0.5, 0.58), "grass", 3.5), 0.0)
	_town_streets()
	var dirt := Art.ground_mat(Color("e0bf8c"), Color("d2ad78"), 0, 1.3, Color(0.55, 0.5, 0.58), "dirt", 3.0)
	slab(Vector3(2.2, 0.03, 19), Vector3(-9, 0.015, 11.0), dirt)
	slab(Vector3(2.0, 0.03, 19), Vector3(14.5, 0.015, 11.0), dirt)
	slab(Vector3(2.0, 0.03, 13), Vector3(-22, 0.015, 8.0), dirt)
	slab(Vector3(2.0, 0.03, 13), Vector3(22, 0.015, 8.0), dirt)
	slab(Vector3(46, 0.03, 2.0), Vector3(0, 0.015, 14.5), dirt)
	# South of the stream: the paths cross the bridges and meet in front of the Wishing Tree.
	slab(Vector3(25.5, 0.03, 2.0), Vector3(2.75, 0.015, 25.8), dirt)
	slab(Vector3(2.2, 0.03, 4.2), Vector3(-9, 0.015, 23.9), dirt)
	slab(Vector3(2.0, 0.03, 4.2), Vector3(14.5, 0.015, 23.9), dirt)
	# Soft round caps where paths meet and turn.
	for p in [Vector3(-9, 0, 14.5), Vector3(14.5, 0, 14.5), Vector3(-22, 0, 14.5), Vector3(22, 0, 14.5),
			Vector3(-9, 0, 25.8), Vector3(14.5, 0, 25.8), Vector3(1, 0, 25.8)]:
		var cap := MeshInstance3D.new()
		cap.mesh = Art.cyl(1.35, 1.35, 0.03)
		cap.material_override = dirt
		cap.position = p + Vector3(0, 0.017, 0)
		cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(cap)

	# Main Street faces the park; North Avenue has the tower, library and boutique.
	_build_home(DOORS["home"] - Vector3(0, 0, 2.8))
	_build_cafe(DOORS["cafe"] - Vector3(0, 0, 3.4))
	_build_library(DOORS["library"] - Vector3(0, 0, 3.8))
	_build_spellwork(DOORS["tower_door"] - Vector3(0, 0, 3.9))
	_build_boutique(DOORS["boutique"] - Vector3(0, 0, 2.8))
	_town_shops()

	# Street furniture
	for x in [-38, -28, -16, -6, 6, 16, 28, 38]:
		lamp(Vector3(x, 0, -4.6), x == -6)
	for x in [-34, -18, -4, 5, 19, 34]:
		lamp(Vector3(x, 0, 1.3), false, Color("ffc2e0"))
	for x in [-38, -28, -15, -6, 6, 15, 28, 38]:
		lamp(Vector3(x, 0, -20.6), false)
	for x in [-26, -10, 10, 26]:
		lamp(Vector3(x, 0, -27.4), x == 10, Color("ffc2e0"))
	var mailbox := Art.node(self, "Mailbox", Vector3(-6, 0, -5.6))
	Art.part(mailbox, Art.cyl(0.06, 0.06, 1.0), Color("5a4a7a"), Vector3(0, 0.5, 0))
	Art.part(mailbox, Art.box(Vector3(0.5, 0.45, 0.6)), Color("5b8def"), Vector3(0, 1.15, 0))
	Art.part(mailbox, Art.cyl(0.25, 0.25, 0.6), Color("5b8def"), Vector3(0, 1.38, 0), Vector3(90, 0, 0))
	Art.collider_round(self, 0.3, 1.5, Vector3(-6, 0, -5.6))
	sign_board(Vector3(11.5, 1.9, 1.3), "Sky-Tram Stop", Color("e0f0ff"), 30)
	batch.add(Art.cyl(0.05, 0.05, 1.7), Color("5a4a7a"), Vector3(11.5, 0.85, 1.25))
	var vend := Art.node(self, "Vending", Vector3(-27, 0, -6.6))
	Art.part(vend, Art.box(Vector3(1.3, 2.2, 0.9)), Color("ff8fb8"), Vector3(0, 1.1, 0))
	Art.part(vend, Art.box(Vector3(0.9, 1.3, 0.1)), Color("bfe8ff"), Vector3(0, 1.3, 0.45), Vector3.ZERO, Vector3.ONE, 0.6)
	for i in 6:
		Art.part(vend, Art.sphere(0.08), [Color("ff6b8a"), Color("7cff9a"), Color("7cc8ff")][i % 3], Vector3(-0.25 + (i % 3) * 0.25, 1.05 + int(i / 3) * 0.45, 0.5), Vector3.ZERO, Vector3.ONE, 2.0, false)
	Art.collider(self, Vector3(1.3, 2, 0.9), Vector3(-27, 1, -6.6))
	add_interactable("vending", Vector3(-27, 0, -5.6), 1.4, "Use the Potion Machine")

	_tram = Art.node(self, "Tram", Vector3(-40, 7.5, -2.3))
	Art.part(_tram, Art.capsule(0.9, 3.6), Color("ffd36b"), Vector3.ZERO, Vector3(0, 0, 90))
	Art.part(_tram, Art.capsule(0.95, 2.4), Color("ff8fb8"), Vector3(0, 1.4, 0), Vector3(0, 0, 90))
	for i in 4:
		Art.part(_tram, Art.box(Vector3(0.5, 0.45, 0.1)), Color("fff3b0"), Vector3(-1.1 + i * 0.7, 0.1, 0.85), Vector3.ZERO, Vector3.ONE, 1.5, false)
	Art.ambient(_tram, Vector3(-2, 0, 0), Vector3(0.3, 0.3, 0.3), Color("ffe8a0"), 12, "sparkle", 0.3, 1.0, Vector3(-1, 0, 0))

	# ---- Petal Park ----
	var pond_c := Vector3(6, 0, 8.5)
	_water_disc(pond_c, 3.0)
	Art.part(self, Art.torus(2.9, 3.4), Color("e6d8c2"), pond_c + Vector3(0, 0.05, 0), Vector3.ZERO, Vector3(1, 1.6, 1))
	var fountain := Art.node(self, "Fountain", pond_c)
	Art.part(fountain, Art.cyl(0.7, 0.9, 0.5), Color("e8e0f5"), Vector3(0, 0.25, 0))
	Art.part(fountain, Art.cyl(0.2, 0.25, 1.1), Color("e8e0f5"), Vector3(0, 0.9, 0))
	var crystal := Art.part(fountain, Art.sphere(0.35), Color("8fe8ff"), Vector3(0, 1.9, 0), Vector3.ZERO, Vector3(0.7, 1.4, 0.7), 2.2)
	floater(crystal, 0.15)
	Art.light(fountain, Vector3(0, 1.9, 0), Color("8fe8ff"), 1.5, 6.0)
	var spray := Art.ambient(fountain, Vector3(0, 1.5, 0), Vector3(0.2, 0.1, 0.2), Color("c8f0ff"), 24, "soft", 0.18, 1.2, Vector3(0, 2.0, 0))
	spray.gravity = Vector3(0, -3.5, 0)
	spray.spread = 25
	Art.collider_round(self, 3.3, 1.0, pond_c)
	batch.add(Art.sphere(0.6), Color("b8aed0"), pond_c + Vector3(2.2, 0.1, 1.6), Vector3.ZERO, Vector3(1.2, 0.5, 1))
	for a in [0.5, 2.3, 4.0]:
		batch.add(Art.cyl(0.35, 0.35, 0.02), Color("6cc978"), pond_c + Vector3(cos(a) * 2.0, 0.1, sin(a) * 2.0))
		batch.add(Art.sphere(0.08), Color("ffc2e0"), pond_c + Vector3(cos(a) * 2.0, 0.16, sin(a) * 2.0))

	_gazebo(Vector3(-30, 0, 12))
	_hedge_garden(Vector3(29, 0, 11))
	_stream(21.0)
	_wishing_tree(Vector3(1, 0, 23.8))

	for fb in [[Vector3(-16, 0, 6.5), Vector2(6, 3), 70], [Vector3(-4, 0, 7.5), Vector2(5, 3), 55],
			[Vector3(-15, 0, 10.5), Vector2(4, 2), 35], [Vector3(19, 0, 6), Vector2(3, 4), 40],
			[Vector3(0, 0, 3.5), Vector2(10, 0.8), 45], [Vector3(-36, 0, 6), Vector2(4, 3), 45],
			[Vector3(-20, 0, 18), Vector2(8, 2), 60], [Vector3(10, 0, 18), Vector2(8, 2), 60],
			[Vector3(-18, 0, 26), Vector2(10, 3), 70], [Vector3(20, 0, 26), Vector2(10, 3), 70]]:
		flower_bed(fb[0], fb[1], fb[2])
	grass_tufts(Vector3(0, 0, 11), Vector2(80, 16), 380)
	grass_tufts(Vector3(0, 0, 26), Vector2(80, 5), 160)
	bench(Vector3(-12, 0, 5.3), 180)
	bench(Vector3(-5.5, 0, 10.5), 0)
	bench(Vector3(18, 0, 11), -90)
	bench(Vector3(-3, 0, 17), 0)
	lamp(Vector3(-9, 0, 4.5), false, Color("ffc2e0"))
	lamp(Vector3(12, 0, 12), false, Color("ffc2e0"))
	lamp(Vector3(-24, 0, 15), false, Color("ffc2e0"))
	lamp(Vector3(24, 0, 15), true, Color("ffc2e0"))
	Art.ambient(self, Vector3(0, 1.2, 11), Vector3(36, 1.0, 8), Color("fff3a0"), 90, "soft", 0.22, 5.0)
	Art.ambient(self, Vector3(0, 1.2, 26), Vector3(36, 1.0, 3), Color("fff3a0"), 40, "soft", 0.22, 5.0)

	# Edges: low hedges in front of the camera, trees at the far sides.
	for i in 52:
		bush(Vector3(-41 + i * 1.6, 0, 29.6), 0.8, i % 3 == 0)
	for z in [4, 8, 12, 16]:
		tree(Vector3(-40.5, 0, z), z == 8 or z == 24, 1.0)
		tree(Vector3(40.5, 0, z), z == 4 or z == 16, 1.0)
	for p in [Vector3(-19, 0, 4.5), Vector3(-36, 0, 17), Vector3(-2, 0, 5.2), Vector3(11.5, 0, 5), Vector3(20, 0, 7),
			Vector3(35, 0, 5), Vector3(-26, 0, 5), Vector3(36, 0, 18)]:
		tree(p, randf() < 0.5)
	# Bushes flank every front door.
	for id in DOORS:
		var d: Vector3 = DOORS[id]
		bush(d + Vector3(-2.6, 0, -0.1))
		bush(d + Vector3(2.6, 0, -0.1))
	for p in [Vector3(-41, 0, 2), Vector3(41, 0, 2)]:
		bush(p)

	for data in [[Vector3(-40, 14, -55), 5.0], [Vector3(10, 18, -70), 7.0], [Vector3(45, 11, -50), 4.0], [Vector3(-65, 20, -80), 8.0], [Vector3(60, 22, -85), 6.0]]:
		_island(data[0], data[1])
	for i in 9:
		batch.add(Art.sphere(12.0, true), Color("8a7bc0").lerp(Color("b49ad8"), i / 9.0), Vector3(-96 + i * 24, -1, -85 - (i % 2) * 10), Vector3.ZERO, Vector3(1.3, 0.8, 1))

	_city_dressing()

	invisible_wall(Vector3(90, 4, 1), Vector3(0, 2, -40.0))
	invisible_wall(Vector3(90, 4, 1), Vector3(0, 2, 30.0))
	invisible_wall(Vector3(1, 4, 72), Vector3(-42, 2, -5))
	invisible_wall(Vector3(1, 4, 72), Vector3(42, 2, -5))

	shard("s1", SHARD_S1)
	shard("s2", Vector3(3.4, 0, 26.6))

	add_npc("pip", Models.owl(), Vector3(-7.2, 0, -5.2), 20, "Talk to Pip")
	add_npc("sparkle", Models.unicorn(), Vector3(9.8, 0, 0.9), 150, "Talk to Sparkle", 2.0)
	add_npc("reginald", Models.humanoid({"robe": Color("9aa3b8"), "hat": "helmet", "hair_style": "none",
		"extras": ["briefcase", "cape", "tie"], "accent": Color("e05a7a")}), Vector3(-12, 0, 0.9), 200, "Talk to Sir Reginald")
	add_npc("merlo", Models.humanoid({"robe": Color("5b8def"), "hair": Color("f0f0f0"), "hat": "wizard",
		"hair_style": "bob", "extras": ["beard"], "accent": Color("ffd36b")}), Vector3(-12, 0, 6.3), 0, "Talk to Grandpa Merlo")
	var marina := Models.humanoid({"robe": Color("5fd6c9"), "hair": Color("ff9fc4"), "hair_style": "long",
		"extras": ["tail_fin"], "accent": Color("c3a6ff")})
	add_npc("marina", marina, pond_c + Vector3(2.2, 0.35, 1.6), -30, "Talk to Marina", 2.8)
	add_npc("thistle", Models.humanoid({"robe": Color("c38bff"), "hair": Color("e8e8f0"), "hat": "witch",
		"hair_style": "bun", "extras": ["glasses"], "accent": Color("7cd6b8"), "scale": 0.9}), Vector3(-30, 0, 16.0), 0, "Talk to Nana Thistle")
	add_npc("gardener", Models.humanoid({"robe": Color("7cc97a"), "hair": Color("c9703a"), "hair_style": "pigtails",
		"extras": ["apron", "ears"], "accent": Color("ffd36b")}), Vector3(29, 0, 7.4), 200, "Talk to Poppy")

	add_interactable("home", DOORS["home"], 1.6, "Enter Home")
	add_interactable("cafe", DOORS["cafe"], 1.6, "Enter the Bubbling Cauldron")
	add_interactable("library", DOORS["library"], 1.7, "Enter the Moonlight Library")
	add_interactable("boutique", DOORS["boutique"], 1.7, "Enter Velour's Boutique")
	add_interactable("tower_door", DOORS["tower_door"], 1.4, "", true)
	if Game.state["quest"] == 4:
		spawn_badge(Vector3(-18, 0, 12))
	_side_collectibles()

	critter_spawns = []
	var west := Rect2(-38, 4, 28, 12.5)
	var east := Rect2(10.5, 4, 27, 12.5)
	var meadow := Rect2(-36, 23, 72, 5)
	# Once you've started work, a few elites (Swift, Armored, Blazing) roam the park.
	var elite_chance := 0.0 if Game.state["quest"] < 3 else 0.14
	for i in 6:
		critter_spawns.append({"id": Game.PARK_POOL.pick_random(), "pos": Vector3(randf_range(-36, -12), 0, randf_range(5, 15)), "area": west,
			"elite": randf() < elite_chance})
	for i in 5:
		critter_spawns.append({"id": Game.PARK_POOL.pick_random(), "pos": Vector3(randf_range(12, 36), 0, randf_range(5, 15)), "area": east,
			"elite": randf() < elite_chance})
	for i in 6:
		critter_spawns.append({"id": Game.PARK_POOL.pick_random(), "pos": Vector3(randf_range(-34, 34), 0, randf_range(23.5, 27.5)), "area": meadow,
			"elite": randf() < elite_chance * 1.5})


# ============================================================ TOWN GRID
## Front doors. Main Street (z = -2.3) faces Petal Park; North Avenue
## (z = -24) is joined to it by Maple Lane, Market Walk and Oak Lane.
const DOORS := {
	"home": Vector3(-33, 0, -8.2), "cafe": Vector3(-11, 0, -8.1),
	"library": Vector3(-33, 0, -30.2), "tower_door": Vector3(0, 0, -31.2), "boutique": Vector3(33, 0, -30.2),
}
const SHARD_S1 := Vector3(-28, 0, -17.2)
const MAIN_Z := -2.3
const NORTH_Z := -24.0
const LANES := [-22.0, 22.0]
const ROAD_W := 4.2


func _town_streets() -> void:
	var plaza := Art.ground_mat(Color("e6c6de"), Color("d8b6d2"), 1, 1.2, Color("9d7f9c"), "cobble", 4.0)
	var road := Art.ground_mat(Color("8a82ae"), Color("7b739f"), 1, 0.9, Color("5b5480"), "asphalt", 5.0)
	# Sidewalks
	slab(Vector3(86, 0.04, 3.8), Vector3(0, 0.02, -6.2), plaza)
	slab(Vector3(86, 0.04, 1.6), Vector3(0, 0.02, 0.6), plaza)
	slab(Vector3(86, 0.04, 2.2), Vector3(0, 0.02, NORTH_Z + ROAD_W / 2 + 1.1), plaza)
	slab(Vector3(86, 0.04, 3.8), Vector3(0, 0.02, NORTH_Z - ROAD_W / 2 - 1.9), plaza)
	# Market Walk: a wide pedestrian street up to the tower.
	slab(Vector3(5.0, 0.042, 12.0), Vector3(0, 0.021, -14.0), plaza)
	slab(Vector3(8.0, 0.043, 3.0), Vector3(0, 0.022, DOORS["tower_door"].z + 1.2), plaza)
	# Roads
	slab(Vector3(86, 0.045, ROAD_W), Vector3(0, 0.022, MAIN_Z), road)
	slab(Vector3(86, 0.045, ROAD_W), Vector3(0, 0.022, NORTH_Z), road)
	var lane_len := absf(NORTH_Z - MAIN_Z) - ROAD_W
	for x in LANES:
		slab(Vector3(ROAD_W, 0.046, lane_len), Vector3(x, 0.023, (MAIN_Z + NORTH_Z) / 2), road)
		# Narrow sidewalks along the lanes.
		for sx in [-1, 1]:
			slab(Vector3(1.2, 0.041, lane_len - 3.8), Vector3(x + sx * (ROAD_W / 2 + 0.6), 0.02, (MAIN_Z + NORTH_Z) / 2 + 0.1), plaza)
	# Center dashes, skipping intersections.
	var cross := LANES + [0.0]
	for z in [MAIN_Z, NORTH_Z]:
		for x in range(-42, 43, 3):
			var near := false
			for cx in cross:
				if absf(x - cx) <= 3.0:
					near = true
			if not near:
				batch.add(Art.box(Vector3(1.4, 0.02, 0.18)), Color("ffe08a"), Vector3(x, 0.05, z))
	for x in LANES:
		for i in 4:
			batch.add(Art.box(Vector3(0.18, 0.02, 1.4)), Color("ffe08a"), Vector3(x, 0.05, MAIN_Z - 5.5 - i * 3.0))
	# Zebra crossings at every corner of the grid.
	for z in [MAIN_Z, NORTH_Z]:
		for cx in cross:
			var off := 3.2 if cx != 0.0 else 0.0
			for side in ([-1, 1] if off > 0.0 else [0]):
				for i in 6:
					batch.add(Art.box(Vector3(0.35, 0.02, 3.6)), Color("fbf7ff"), Vector3(cx + side * off - 1.5 + i * 0.6, 0.052, z))
	for x in LANES:
		for z in [MAIN_Z - ROAD_W / 2 - 1.2, NORTH_Z + ROAD_W / 2 + 1.2]:
			for i in 6:
				batch.add(Art.box(Vector3(3.6, 0.02, 0.35)), Color("fbf7ff"), Vector3(x, 0.053, z - 1.5 + i * 0.6))
	# Traffic lights on the lane corners.
	for x in LANES:
		for z in [MAIN_Z - ROAD_W / 2 - 0.4, NORTH_Z + ROAD_W / 2 + 0.4]:
			var corner := Vector3(x + 2.6 * signf(x), 0, z)
			batch.add_kit("city/trafficlight_A", corner, 0.0 if z > NORTH_Z else 180.0, 3.2, "~#c9b3f0")
			Art.collider_round(self, 0.2, 2.0, corner)
	# Street signs
	for s in [[Vector3(-19.2, 0, -8.8), "Maple Ln", 90.0], [Vector3(19.2, 0, -8.8), "Oak Ln", -90.0],
			[Vector3(3.0, 0, -8.6), "Market Walk", 0.0], [Vector3(-6, 0, -20.4), "North Ave", 0.0]]:
		var p: Vector3 = s[0]
		batch.add(Art.cyl(0.05, 0.05, 2.0), Color("5a4a7a"), p + Vector3(0, 1.0, 0))
		sign_board(p + Vector3(0, 2.2, 0), s[1], Color("e8f4ff"), 28, s[2])


## KayKit buildings fill the blocks between the landmarks: shops on Main
## Street, offices on North Avenue, gardens and a little square in between.
func _town_shops() -> void:
	var shops := [
		# [path, position, rotation, scale, tint, sign]
		["city/building_B_withoutBase", Vector3(11, 0, -12.2), 0.0, 4.6, "=#ffd6e6", "Bakery"],
		["city/building_A_withoutBase", Vector3(33, 0, -12.0), 0.0, 4.8, "=#d6e8ff", "Post Office"],
		["city/building_E_withoutBase", Vector3(-16, 0, -34.2), 0.0, 4.2, "=#e6dcff", "Guild Hall"],
		["city/building_G_withoutBase", Vector3(16, 0, -34.2), 0.0, 4.2, "=#fff0d6", "Apothecary"],
	]
	for s in shops:
		var p: Vector3 = s[1]
		var sc: float = s[3]
		batch.add_kit(s[0], p, s[2], sc, s[4])
		var foot: AABB = Kit.bounds(s[0])
		Art.collider(self, Vector3(foot.size.x * sc, 4, foot.size.z * sc), p + Vector3(0, 2, 0))
		sign_board(p + Vector3(0, 3.0, foot.end.z * sc + 0.15), s[5], Color("fff4e0"), 30)
	# Back gardens between Main Street and North Avenue.
	for x in range(-40, 41, 3):
		if absf(x - LANES[0]) < 3.5 or absf(x - LANES[1]) < 3.5 or absi(x) < 4:
			continue
		batch.add_kit("medieval/fence_wood_straight", Vector3(x, 0, -19.2), 90.0, 2.6, "=#fff0f5")
	for p in [Vector3(-38, 0, -16.5), Vector3(-30, 0, -16.8), Vector3(-15, 0, -16.5), Vector3(-7, 0, -17),
			Vector3(8, 0, -16.8), Vector3(14, 0, -16.5), Vector3(29, 0, -16.8), Vector3(37, 0, -16.5)]:
		if absi(int(p.x)) % 2 == 0:
			tree(p, absi(int(p.x)) % 3 == 0, 0.9)
		else:
			pine(p, 0.9)
	flower_bed(Vector3(-34, 0, -17.5), Vector2(4, 1.5), 30)
	flower_bed(Vector3(32, 0, -17.5), Vector2(4, 1.5), 30)
	# The little square on Market Walk: a wishing well and benches.
	batch.add_kit("medieval/building_well_blue", Vector3(0, 0, -15.5), 0.0, 3.0, "~#e8d8ff")
	Art.collider_round(self, 1.1, 2.0, Vector3(0, 0, -15.5))
	bench(Vector3(-2.0, 0, -12.2), 90)
	bench(Vector3(2.0, 0, -12.2), -90)
	for x in [-2.0, 2.0]:
		batch.add_kit("city/bush", Vector3(x, 0, -18.6), 0.0, 3.0)
	# Street trees along North Avenue.
	for x in [-36, -26, -12, 12, 26, 36]:
		tree(Vector3(x, 0, -21.4), x % 4 == 0, 0.75)


## KayKit city bits and fantasy buildings: street life along the road,
## a pastel skyline behind the shops and a storybook countryside beyond the park.
func _city_dressing() -> void:
	# Parked cars (magic still needs parking) along the far side of the road.
	var cars := ["city/car_taxi", "city/car_hatchback", "city/car_sedan", "city/car_stationwagon"]
	var car_cols := ["", "~#ffb3d1", "~#b8d8ff", "~#c9b3f0", "~#ffe0a0", "~#a8ecd0"]
	var i := 0
	var parked := []
	for x in [-38.0, -30.5, -15.0, -6.0, 6.5, 15.0, 31.0, 38.5]:
		parked.append(Vector3(x, 0, MAIN_Z + 1.4))
	for x in [-36.0, -12.0, 8.0, 34.0]:
		parked.append(Vector3(x, 0, NORTH_Z - 1.4))
	for p in parked:
		batch.add_kit(cars[i % 4], p, 90.0 if i % 2 == 0 else -90.0, 2.6, car_cols[i % car_cols.size()])
		Art.collider(self, Vector3(2.5, 1.2, 1.2), p + Vector3(0, 0.6, 0))
		i += 1
	for x in [-26.5, -12.5, 12.5, 26.5]:
		batch.add_kit("city/firehydrant", Vector3(x, 0, -4.5), 0.0, 3.0, "=#ff9fb8")
		batch.add_kit("city/firehydrant", Vector3(x + 3.0, 0, NORTH_Z - 2.6), 0.0, 3.0, "=#ff9fb8")
	for x in [-33.0, -7.5, 7.5, 21.5]:
		batch.add_kit("city/trash_A", Vector3(x, 0, 1.0), 0.0, 3.2, "=#c9b3f0")
	for x in [-18.0, 18.0]:
		batch.add_kit("city/dumpster", Vector3(x, 0, -17.5), 0.0, 3.0, "=#a8d8c0")
		Art.collider(self, Vector3(1.8, 1.2, 1.1), Vector3(x, 0.6, -17.5))
	# Skyline: pastel office towers behind the shop row (people still work 9 to 5!).
	var towers := ["city/building_C_withoutBase", "city/building_D_withoutBase", "city/building_H_withoutBase",
		"city/building_F_withoutBase", "city/building_G_withoutBase", "city/building_E_withoutBase"]
	var tints := ["=#e8d8ff", "=#ffd8e8", "=#d8ecff", "=#fff0d8", "=#e0f5e8"]
	i = 0
	for x in range(-52, 53, 7):
		var z := -46.0 - float((i * 5) % 3) * 3.0
		batch.add_kit(towers[i % towers.size()], Vector3(x, -0.3, z), float((i % 2) * 180), 4.2 + float(i % 3) * 0.6, tints[i % tints.size()])
		i += 1
	batch.add_kit("city/watertower", Vector3(-46, 0, -42), 0.0, 5.0, "=#c9b3f0")
	# Storybook countryside past the park.
	batch.add_kit("medieval/building_windmill_blue", Vector3(-30, 0, 40), 30.0, 6.0)
	batch.add_kit("medieval/building_church_blue", Vector3(8, 0, 44), 0.0, 6.0)
	batch.add_kit("medieval/building_tower_A_blue", Vector3(34, 0, 41), -20.0, 5.5)
	batch.add_kit("medieval/building_home_A_blue", Vector3(-12, 0, 38), 15.0, 5.0)
	batch.add_kit("medieval/building_tavern_blue", Vector3(22, 0, 37), -10.0, 5.0)
	# A soft forest frames the park on three sides.
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for k in 90:
		var p: Vector3
		match k % 3:
			0: p = Vector3(rng.randf_range(-58, -45), 0, rng.randf_range(-40, 40))
			1: p = Vector3(rng.randf_range(45, 58), 0, rng.randf_range(-40, 40))
			_: p = Vector3(rng.randf_range(-50, 50), 0, rng.randf_range(31.5, 34))
		var v: String = ["", "", "", "cedar", "cedar", "blossom", "autumn"][rng.randi() % 7]
		_tree_visual(p, v, rng.randf_range(1.0, 1.5))
	# A little flower market in the park.
	for data in [[Vector3(-27.5, 0, 2.6), "flag_red"], [Vector3(-30.5, 0, 2.6), "flag_blue"]]:
		batch.add_kit("medieval/tent", data[0], 0.0, 4.0, "=#ffc2e0" if data[1] == "flag_red" else "=#c9e0ff")
		Art.collider_round(self, 0.9, 1.5, data[0])
	for p in [Vector3(-26, 0, 3.4), Vector3(-32, 0, 3.2)]:
		batch.add_kit("medieval/barrel", p, 0.0, 3.5)
	# Rocks and lilies for texture.
	for p in [Vector3(-14, 0, 14), Vector3(3, 0, 12.5), Vector3(22, 0, 13), Vector3(-33, 0, 9), Vector3(33, 0, 14), Vector3(-6, 0, 20)]:
		batch.add_kit(["nature/rock_single_C", "nature/rock_single_E", "nature/rock_single_D"][absi(int(p.x)) % 3], p, p.z * 20.0, 3.5)
	# Floating clouds drift over the sky.
	for data in [[Vector3(-30, 16, -40), 5.0], [Vector3(20, 20, -48), 7.0], [Vector3(50, 15, -30), 4.0], [Vector3(-60, 22, -30), 6.0]]:
		var c := Kit.spawn(self, "nature/cloud_big", data[0], randf() * 360.0, data[1], "=#ffffff")
		floater(c, 0.6)


const BOOK_SPOTS := [Vector3(-27, 0, 2.2), Vector3(20, 0, -5.4), Vector3(-2, 0, 18.5), Vector3(33, 0, 21)]
const YARN_SPOTS := [Vector3(-38, 0, 10), Vector3(-6, 0, 25.5), Vector3(26, 0, 4.5), Vector3(38, 0, 26), Vector3(-19, 0, 0.9)]
const PEARL_SPOT := Vector3(-22, 0, 19.2)


## Side-quest items appear only while their quest is active.
func _side_collectibles() -> void:
	if map_id != "city":
		return
	if Game.side_state("books") == "active":
		for i in BOOK_SPOTS.size():
			_collectible("book_%d" % i, BOOK_SPOTS[i], "book")
	if Game.side_state("yarn") == "active":
		for i in YARN_SPOTS.size():
			_collectible("yarn_%d" % i, YARN_SPOTS[i], "yarn")
	if Game.side_state("pearl") == "active":
		_collectible("pearl_0", PEARL_SPOT, "pearl")


func _collectible(cid: String, pos: Vector3, kind: String) -> void:
	if Game.state["collected"].has(cid) or has_node("Col_" + cid):
		return
	var n := Art.node(self, "Col_" + cid, pos + Vector3(0, 0.9, 0))
	match kind:
		"book":
			Art.part(n, Art.box(Vector3(0.45, 0.6, 0.14)), [Color("ff8fb8"), Color("7cc8ff"), Color("ffd36b"), Color("9fffb8")][absi(cid.hash()) % 4], Vector3.ZERO, Vector3(10, 0, 15), Vector3.ONE, 0.8)
			for s in [-1, 1]:
				Art.part(n, Art.sphere(0.2), Color(1, 1, 1, 0.7), Vector3(0.3 * s, 0.1, 0), Vector3(0, 0, 30 * s), Vector3(1.2, 0.5, 0.1), 0.6, false)
		"yarn":
			Art.part(n, Art.sphere(0.28), [Color("ff9fc4"), Color("c3a6ff"), Color("8fe0c8"), Color("ffd36b"), Color("7cc8ff")][absi(cid.hash()) % 5], Vector3.ZERO, Vector3.ZERO, Vector3.ONE, 0.3)
			Art.part(n, Art.torus(0.25, 0.3), Color.WHITE, Vector3.ZERO, Vector3(60, 20, 0), Vector3.ONE, 0.2, false)
		"pearl":
			Art.part(n, Art.sphere(0.4, true), Color("f5c7e0"), Vector3(0, -0.2, 0), Vector3(180, 0, 0), Vector3(1, 0.5, 1))
			Art.part(n, Art.sphere(0.16), Color("fffaf0"), Vector3(0, -0.05, 0), Vector3.ZERO, Vector3.ONE, 2.0)
	Art.ambient(n, Vector3.ZERO, Vector3(0.3, 0.3, 0.3), Color("fff3b0"), 8, "sparkle", 0.2, 1.2)
	floater(n, 0.2)
	spinner(n, 50)
	add_interactable("col_" + cid, pos, 1.2, "", true)


func _water_disc(c: Vector3, r: float) -> void:
	var water := MeshInstance3D.new()
	water.mesh = Art.cyl(r, r, 0.06, 48)
	var wm := ShaderMaterial.new()
	wm.shader = Art.shader("water2")
	wm.set_shader_parameter("shape", 0)
	wm.set_shader_parameter("center", Vector2(c.x, c.z))
	wm.set_shader_parameter("size", Vector2(r, r))
	water.material_override = wm
	water.position = c + Vector3(0, 0.05, 0)
	add_child(water)


func _stream(z: float) -> void:
	var water := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(90, 0.06, 2.6)
	water.mesh = bm
	var wm := ShaderMaterial.new()
	wm.shader = Art.shader("water2")
	wm.set_shader_parameter("shape", 1)
	wm.set_shader_parameter("center", Vector2(0, z))
	wm.set_shader_parameter("size", Vector2(45, 1.3))
	wm.set_shader_parameter("flow", 0.6)
	water.material_override = wm
	water.position = Vector3(0, 0.03, z)
	add_child(water)
	# Soft sandy banks with rounded pebbles, like a river in a cozy village.
	for side in [-1, 1]:
		slab(Vector3(90, 0.03, 0.9), Vector3(0, 0.012, z + side * 1.55), Art.ground_mat(Color("f2dfb4"), Color("e8d2a2"), 0, 1.3, Color(0.55, 0.5, 0.58), "dirt", 2.5))
		for x in range(-44, 45, 3):
			var px := x + randf() * 1.5
			batch.add(Art.sphere(0.3), Color("cfc6bc").lerp(Color("b9c4cf"), randf()), Vector3(px, 0.04, z + side * (1.35 + randf() * 0.25)), Vector3(0, randf() * 90, 0), Vector3(1.3, 0.45, 1))
	var bridges := [-9.0, 14.5]
	# Colliders between the bridges so you can only cross on them.
	var edges := [-44.0]
	for b in bridges:
		edges.append(b - 1.3)
		edges.append(b + 1.3)
	edges.append(44.0)
	for i in range(0, edges.size(), 2):
		var w: float = edges[i + 1] - edges[i]
		Art.collider(self, Vector3(w, 2, 2.4), Vector3(edges[i] + w / 2, 1, z))
	for b in bridges:
		var n := Art.node(self, "Bridge", Vector3(b, 0, z))
		for i in 7:
			var t := (i - 3) / 3.0
			Art.part(n, Art.box(Vector3(2.4, 0.15, 0.5)), Color("c98a5c"), Vector3(0, 0.25 * (1.0 - t * t) + 0.08, t * 1.7))
		for sx in [-1, 1]:
			for i in 5:
				var t := (i - 2) / 2.0
				Art.part(n, Art.cyl(0.05, 0.05, 0.7), Color("8b5a3c"), Vector3(1.15 * sx, 0.6 + 0.2 * (1.0 - t * t), t * 1.7))
			Art.part(n, Art.box(Vector3(0.08, 0.08, 3.6)), Color("ff9fc4"), Vector3(1.15 * sx, 0.98, 0))


func _gazebo(c: Vector3) -> void:
	var n := Art.node(self, "Gazebo", c)
	Art.part(n, Art.cyl(3.0, 3.1, 0.35, 8), Color("f1e3ee"), Vector3(0, 0.17, 0))
	for i in 8:
		var a := i * TAU / 8
		if i == 2:
			continue
		Art.part(n, Art.cyl(0.12, 0.12, 2.6), Color("fff4f8"), Vector3(cos(a) * 2.7, 1.6, sin(a) * 2.7))
	Art.part(n, Art.cyl(0.2, 3.4, 1.6, 8), Color("c38bff"), Vector3(0, 3.6, 0))
	Art.part(n, Art.sphere(0.3), Color("ffe27a"), Vector3(0, 4.6, 0), Vector3.ZERO, Vector3.ONE, 1.5)
	Art.light(n, Vector3(0, 2.6, 0), Color("ffd9a8"), 1.2, 6.0)
	Art.part(n, Art.box(Vector3(1.4, 0.4, 0.6)), Color("c98a5c"), Vector3(0, 0.55, 0.2))
	Art.collider(self, Vector3(1.4, 1, 0.6), c + Vector3(0, 0.5, 0.2))
	for i in 8:
		var a := i * TAU / 8
		if i == 2:
			continue
		Art.collider_round(self, 0.2, 2.0, c + Vector3(cos(a) * 2.7, 0, sin(a) * 2.7))


func _hedge_garden(c: Vector3) -> void:
	for data in [[Vector3(-4, 0, -3), Vector3(6, 1.1, 0.8)], [Vector3(4, 0, -3), Vector3(6, 1.1, 0.8)],
			[Vector3(-4, 0, 3), Vector3(6, 1.1, 0.8)], [Vector3(4, 0, 3), Vector3(6, 1.1, 0.8)],
			[Vector3(-6.6, 0, 0), Vector3(0.8, 1.1, 6.8)], [Vector3(6.6, 0, 0), Vector3(0.8, 1.1, 6.8)]]:
		var p: Vector3 = c + data[0]
		var sz: Vector3 = data[1]
		batch.add(Art.box(sz), Color("5dbb70"), p + Vector3(0, sz.y / 2, 0))
		Art.collider(self, sz, p + Vector3(0, sz.y / 2, 0))
	flower_bed(c, Vector2(9, 3.5), 70)
	var arch := Art.node(self, "Arch", c + Vector3(0, 0, 3))
	Art.part(arch, Art.torus(1.25, 1.45), Color("6cc978"), Vector3(0, 0.9, 0), Vector3(90, 0, 0), Vector3(1, 1, 1.4))
	for i in 7:
		var a := PI * i / 6.0
		Art.part(arch, Art.sphere(0.12), [Color("ff8fb8"), Color("ffe27a"), Color("ffffff")][i % 3], Vector3(cos(a) * 1.35, 0.9 + sin(a) * 1.9, 0.1), Vector3.ZERO, Vector3.ONE, 0.3, false)


func _wishing_tree(c: Vector3) -> void:
	var n := Art.node(self, "WishingTree", c)
	Art.part(n, Art.cyl(0.5, 0.8, 3.4), Color("a87a5c"), Vector3(0, 1.7, 0))
	for data in [[Vector3(0, 4.3, 0), 2.4], [Vector3(-1.8, 3.8, 0.4), 1.6], [Vector3(1.9, 3.9, -0.2), 1.7], [Vector3(0.3, 5.6, -0.3), 1.5]]:
		Art.part(n, Art.sphere(data[1]), Color("ffb3d1"), data[0], Vector3.ZERO, Vector3.ONE, 0.15)
	for i in 10:
		var a := i * TAU / 10
		var lan := Art.part(n, Art.sphere(0.14), [Color("ffe27a"), Color("ff9fd8"), Color("8fe8ff")][i % 3], Vector3(cos(a) * 2.3, 2.8 + (i % 3) * 0.4, sin(a) * 2.3), Vector3.ZERO, Vector3(1, 1.3, 1), 3.0, false)
		floater(lan, 0.1)
	Art.ambient(n, Vector3(0, 4, 0), Vector3(3, 2, 3), Color("ffd3e6"), 30, "heart", 0.25, 5.0, Vector3(0, -0.3, 0))
	Art.light(n, Vector3(0, 2.5, 1.5), Color("ffc2e0"), 1.5, 7.0)
	Art.collider_round(self, 0.9, 3.0, c)
	sign_board(c + Vector3(0, 0.9, 1.1), "Wishing Tree", Color("fff4e0"), 30)


func _build_library(c: Vector3) -> void:
	var n := Art.node(self, "Library", c)
	var stone := Color("c9d6f2")
	Art.part(n, Art.box(Vector3(8, 4.2, 6)), stone, Vector3(0, 2.1, 0))
	Art.part(n, Art.box(Vector3(8.4, 0.35, 6.4)), Color("9fb2e0"), Vector3(0, 4.3, 0))
	Art.part(n, Art.sphere(2.6, true), Color("5b8def"), Vector3(0, 4.45, 0), Vector3.ZERO, Vector3(1, 0.8, 1))
	Art.part(n, Art.sphere(0.35), Color("ffe27a"), Vector3(0, 6.7, 0), Vector3.ZERO, Vector3.ONE, 2.0)
	for x in [-2.8, -1.4, 1.4, 2.8]:
		Art.part(n, Art.cyl(0.25, 0.28, 3.6), Color("f4f6ff"), Vector3(x, 1.8, 3.25))
	Art.part(n, Art.box(Vector3(7.2, 0.4, 0.8)), Color("f4f6ff"), Vector3(0, 3.8, 3.3))
	Art.part(n, Art.box(Vector3(1.6, 2.4, 0.15)), Color("5a4a8a"), Vector3(0, 1.2, 3.02))
	Art.part(n, Art.cyl(0.8, 0.8, 0.15), Color("5a4a8a"), Vector3(0, 2.4, 3.02), Vector3(90, 0, 0))
	Art.part(n, Art.cyl(0.55, 0.55, 0.17), Color("ffe6a8"), Vector3(0, 2.5, 3.04), Vector3(90, 0, 0), Vector3.ONE, 1.3, false)
	for x in [-2.1, 2.1]:
		Art.part(n, Art.box(Vector3(0.9, 1.4, 0.12)), Color("ffe6a8"), Vector3(x, 2.0, 3.02), Vector3.ZERO, Vector3.ONE, 1.2, false)
	for i in 3:
		Art.part(n, Art.box(Vector3(3.6 - i * 0.4, 0.15, 0.6)), Color("e8eefc"), Vector3(0, 0.075 + i * 0.15, 3.9 - i * 0.3))
	for i in 5:
		var book := Art.part(n, Art.box(Vector3(0.35, 0.45, 0.12)), [Color("ff8fb8"), Color("7cc8ff"), Color("ffd36b")][i % 3], Vector3(-3.5 + i * 1.75, 5.2 + (i % 2) * 0.5, 2.0), Vector3(0, i * 30, 12), Vector3.ONE, 0.5, false)
		floater(book, 0.3)
		spinner(book, 25)

	sign_board(c + Vector3(0, 4.35, 3.6), "Moonlight Library", Color("eef2ff"), 36)
	Art.collider(self, Vector3(8.2, 4, 6.4), c + Vector3(0, 2, 0))
	for x in [-2.8, -1.4, 1.4, 2.8]:
		Art.collider_round(self, 0.3, 2.0, c + Vector3(x, 0, 3.25))


func _build_boutique(c: Vector3) -> void:
	var n := Art.node(self, "Boutique", c)
	var wall := Color("e8d4ff")
	Art.part(n, Art.box(Vector3(7, 3.6, 5)), wall, Vector3(0, 1.8, 0))
	Art.part(n, Art.prism(Vector3(7.6, 1.8, 5.6)), Color("ff8fb8"), Vector3(0, 4.5, 0))
	Art.part(n, Art.box(Vector3(7.2, 0.3, 5.2)), Color("c3a6ff"), Vector3(0, 3.65, 0))
	for i in 10:
		Art.part(n, Art.box(Vector3(0.7, 0.08, 1.0)), Color("ffffff") if i % 2 else Color("c38bff"), Vector3(-3.15 + i * 0.7, 3.2, 2.9), Vector3(22, 0, 0))
	for x in [-2.3, 2.3]:
		Art.part(n, Art.box(Vector3(1.9, 1.9, 0.12)), Color("fff0f8"), Vector3(x, 1.5, 2.52), Vector3.ZERO, Vector3.ONE, 0.9, false)
		var m := Art.node(n, "Mannequin", Vector3(x, 0.6, 2.2))
		Art.part(m, Art.cyl(0.12, 0.45, 1.0), [Color("7cc8ff"), Color("ffd36b")][int(x > 0)], Vector3(0, 0.5, 0))
		Art.part(m, Art.sphere(0.18), Color("f4e8ff"), Vector3(0, 1.2, 0))
	Art.part(n, Art.box(Vector3(1.3, 2.2, 0.14)), Color("c38bff"), Vector3(0, 1.1, 2.52))
	Art.part(n, Art.sphere(0.08), Color("ffd36b"), Vector3(0.45, 1.1, 2.62), Vector3.ZERO, Vector3.ONE, 1.0, false)
	Art.part(n, Art.sphere(0.35), Color("ff8fb8"), Vector3(0, 2.75, 2.6), Vector3.ZERO, Vector3(1, 1, 0.3), 1.2, false)

	sign_board(c + Vector3(0, 4.05, 2.9), "Velour's Boutique", Color("fff0f8"), 34)
	Art.collider(self, Vector3(7.2, 4, 5.2), c + Vector3(0, 2, 0))


func spawn_badge(pos: Vector3) -> void:
	var n := Art.node(self, "Badge", pos + Vector3(0, 0.6, 0))
	Art.part(n, Art.box(Vector3(0.4, 0.5, 0.05)), Color("fff4e0"), Vector3.ZERO, Vector3(0, 0, 10), Vector3.ONE, 0.6)
	Art.part(n, Art.sphere(0.1), Color("ff7eb6"), Vector3(0, 0.08, 0.04), Vector3.ZERO, Vector3.ONE, 1.0)
	Art.ambient(n, Vector3.ZERO, Vector3(0.4, 0.3, 0.4), Color("ffd36b"), 10, "sparkle", 0.22, 1.2)
	floater(n, 0.1)
	spinner(n, 60)
	add_interactable("badge", pos, 2.2, "", true)
	var cloud := Models.critter("cloud")
	cloud.position = pos + Vector3(1.4, 0, -0.6)
	cloud.rotation_degrees.y = 200
	add_child(cloud)
	var pigeon := Models.critter("pigeon")
	pigeon.position = pos + Vector3(-1.3, 0, -0.4)
	pigeon.rotation_degrees.y = 160
	add_child(pigeon)
	npcs["badge_gang_a"] = cloud
	npcs["badge_gang_b"] = pigeon


func _island(pos: Vector3, s: float) -> void:
	var n := Art.node(self, "Island", pos)
	Art.part(n, Art.cyl(1.0 * s, 0.1 * s, 1.6 * s, 10), Color("9a7fb8"), Vector3(0, -0.8 * s, 0), Vector3.ZERO, Vector3.ONE, 0.0, false)
	Art.part(n, Art.cyl(1.02 * s, 1.0 * s, 0.25 * s, 14), Color("8fd48a"), Vector3(0, 0.1 * s, 0), Vector3.ZERO, Vector3.ONE, 0.0, false)
	for i in 3:
		var a := i * 2.1
		Art.part(n, Art.sphere(0.28 * s), Color("ffb3d1") if i == 1 else Color("6fcf7d"), Vector3(cos(a) * 0.5 * s, 0.5 * s, sin(a) * 0.5 * s), Vector3.ZERO, Vector3.ONE, 0.0, false)
	Art.part(n, Art.sphere(0.08 * s), Color("fff3b0"), Vector3(0, 0.9 * s, 0), Vector3.ZERO, Vector3.ONE, 3.0, false)
	floater(n, 0.6)


func _build_home(c: Vector3) -> void:
	var n := Art.node(self, "Home", c)
	var wall := Color("ffd9e6")
	Art.part(n, Art.box(Vector3(6, 3.2, 5)), wall, Vector3(0, 1.6, 0))
	Art.part(n, Art.box(Vector3(6.2, 0.35, 5.2)), Color("e8b7cc"), Vector3(0, 0.17, 0))
	Art.part(n, Art.prism(Vector3(7.0, 2.4, 5.8)), Color("9d7bd8"), Vector3(0, 4.4, 0))
	Art.part(n, Art.box(Vector3(0.8, 1.6, 0.8)), Color("e8a0b8"), Vector3(1.8, 5.0, -1.0))
	var smoke := Art.ambient(n, Vector3(1.8, 6.0, -1.0), Vector3(0.1, 0.1, 0.1), Color(1, 1, 1, 0.6), 10, "soft", 0.6, 3.0, Vector3(0.2, 0.8, 0))
	smoke.scale_amount_max = 2.0
	# Round wooden door
	Art.part(n, Art.box(Vector3(1.3, 1.8, 0.12)), Color("b0744c"), Vector3(0, 0.9, 2.52))
	Art.part(n, Art.cyl(0.65, 0.65, 0.12), Color("b0744c"), Vector3(0, 1.8, 2.52), Vector3(90, 0, 0))
	Art.part(n, Art.sphere(0.07), Color("ffd36b"), Vector3(0.4, 0.95, 2.62), Vector3.ZERO, Vector3.ONE, 1.0, false)
	Art.part(n, Art.box(Vector3(1.8, 0.12, 0.9)), Color("e8b7cc"), Vector3(0, 0.06, 3.0))
	for x in [-1.9, 1.9]:
		Art.part(n, Art.box(Vector3(1.2, 1.2, 0.1)), Color.WHITE, Vector3(x, 1.9, 2.52))
		Art.part(n, Art.box(Vector3(1.0, 1.0, 0.12)), Color("ffe6a8"), Vector3(x, 1.9, 2.53), Vector3.ZERO, Vector3.ONE, 1.2)
		Art.part(n, Art.box(Vector3(1.3, 0.28, 0.35)), Color("ff9fc4"), Vector3(x, 1.2, 2.7))
		for i in 4:
			Art.part(n, Art.sphere(0.1), [Color("ffe27a"), Color("ffffff"), Color("c3a6ff"), Color("ff6b8a")][i], Vector3(x - 0.45 + i * 0.3, 1.42, 2.7), Vector3.ZERO, Vector3.ONE, 0.2, false)

	var heart := Art.part(n, Art.sphere(0.25), Color("ff7eb6"), Vector3(0, 3.8, 2.95), Vector3.ZERO, Vector3(1, 1, 0.3), 1.2, false)
	heart.name = "HeartSign"
	Art.collider(self, Vector3(6.2, 4, 5.2), c + Vector3(0, 2, 0))


func _build_cafe(c: Vector3) -> void:
	var n := Art.node(self, "Cafe", c)
	Art.part(n, Art.cyl(2.9, 3.1, 3.4, 28), Color("fff1dc"), Vector3(0, 1.7, 0))
	Art.part(n, Art.sphere(4.4, true), Color("ff6b8a"), Vector3(0, 3.2, 0), Vector3.ZERO, Vector3(1, 0.8, 1))
	Art.part(n, Art.cyl(4.4, 4.4, 0.25, 28), Color("ff8fa3"), Vector3(0, 3.2, 0))
	for ab in [[0.5, 0.5], [-0.7, 0.45], [0.0, 1.05], [1.4, 0.3], [-1.5, 0.3], [2.6, 0.7], [-0.2, 0.2]]:
		var a: float = ab[0]
		var b: float = ab[1]
		var sp := Vector3(sin(a) * cos(b) * 4.35, 3.2 + sin(b) * 4.35 * 0.8, cos(a) * cos(b) * 4.35)
		Art.part(n, Art.sphere(0.5), Color("fff8f0"), sp, Vector3(-rad_to_deg(b) + 90, rad_to_deg(a), 0), Vector3(1, 0.3, 1), 0.0, false)
	# Door and round windows
	Art.part(n, Art.box(Vector3(1.4, 2.0, 0.2)), Color("8a5a3c"), Vector3(0, 1.0, 3.0))
	Art.part(n, Art.cyl(0.7, 0.7, 0.2), Color("8a5a3c"), Vector3(0, 2.0, 3.0), Vector3(90, 0, 0))
	Art.part(n, Art.cyl(0.3, 0.3, 0.22), Color("ffe6a8"), Vector3(0, 1.9, 3.03), Vector3(90, 0, 0), Vector3.ONE, 1.4, false)
	for a in [-0.75, 0.75]:
		var p := Vector3(sin(a) * 3.0, 2.0, cos(a) * 3.0)
		Art.part(n, Art.cyl(0.5, 0.5, 0.2), Color.WHITE, p, Vector3(90, rad_to_deg(a), 0))
		Art.part(n, Art.cyl(0.4, 0.4, 0.22), Color("ffe6a8"), p * 1.005, Vector3(90, rad_to_deg(a), 0), Vector3.ONE, 1.3, false)
	# Striped awning
	for i in 7:
		Art.part(n, Art.box(Vector3(0.36, 0.08, 1.0)), Color("ff8fb8") if i % 2 == 0 else Color.WHITE, Vector3(-1.08 + i * 0.36, 3.0, 3.25), Vector3(20, 0, 0))
	# Outdoor tables with mushroom parasols
	for x in [-3.6, 3.6]:
		var t := Art.node(n, "Table", Vector3(x, 0, 3.6))
		Art.part(t, Art.cyl(0.08, 0.1, 0.8), Color("8b5a3c"), Vector3(0, 0.4, 0))
		Art.part(t, Art.cyl(0.55, 0.55, 0.08), Color("fff1dc"), Vector3(0, 0.8, 0))
		Art.part(t, Art.cyl(0.04, 0.04, 1.4), Color("fff1dc"), Vector3(0, 1.5, 0))
		Art.part(t, Art.sphere(0.9, true), Color("ffb3c8") if x < 0 else Color("c3a6ff"), Vector3(0, 2.1, 0), Vector3.ZERO, Vector3(1, 0.5, 1))
		Art.part(t, Art.cyl(0.05, 0.08, 0.2), Color("ffffff"), Vector3(0.2, 0.92, 0.1))
		Art.collider_round(self, 0.6, 1.0, c + Vector3(x, 0, 3.6))
	# The bubbling cauldron
	var caul := Art.node(n, "Cauldron", Vector3(4.2, 0, 1.3))
	Art.part(caul, Art.sphere(0.8), Color("4a3a5a"), Vector3(0, 0.7, 0), Vector3.ZERO, Vector3(1, 0.85, 1))
	Art.part(caul, Art.cyl(0.7, 0.7, 0.1), Color("7cff9a"), Vector3(0, 1.3, 0), Vector3.ZERO, Vector3.ONE, 2.0)
	Art.ambient(caul, Vector3(0, 1.4, 0), Vector3(0.4, 0.05, 0.4), Color("b8ffcf"), 16, "soft", 0.45, 1.8, Vector3(0, 1.0, 0))
	Art.light(caul, Vector3(0, 1.8, 0), Color("7cff9a"), 1.2, 4.0)
	Art.collider_round(self, 0.9, 1.4, c + Vector3(4.2, 0, 1.3))
	sign_board(c + Vector3(0, 3.35, 3.45), "Bubbling Cauldron", Color("fff4e0"), 34)

	Art.collider_round(self, 3.2, 3.0, c)


func _build_spellwork(c: Vector3) -> void:
	var n := Art.node(self, "Spellwork", c)
	var stone := Color("b9a6e8")
	var trim := Color("8f78d0")
	var win := [Color("ffe6a0"), Color("bfe0ff"), Color("ffe6a0"), Color("ffc2e0"), Color("ffe6a0")]
	var tiers := [[Vector3(8, 5, 7), 2.5], [Vector3(7, 5, 6), 7.5], [Vector3(5.8, 4.5, 5), 12.25], [Vector3(4.4, 4, 4), 16.5]]
	for t in tiers:
		var size: Vector3 = t[0]
		var y: float = t[1]
		Art.part(n, Art.box(size), stone, Vector3(0, y, 0))
		Art.part(n, Art.box(Vector3(size.x + 0.3, 0.3, size.z + 0.3)), trim, Vector3(0, y + size.y / 2, 0))
		var cols := int(size.x / 1.2)
		var rows := int(size.y / 1.4)
		window_grid(c + Vector3(0, y + 0.2, 0), cols, rows, Vector2(1.2, 1.3), c.z + size.z / 2 + 0.03, win)
	# Spire, crystal and floating rune ring
	Art.part(n, Art.cyl(0.0, 2.4, 5.0), Color("6a4fb8"), Vector3(0, 21.0, 0))
	var crystal := Art.part(n, Art.sphere(0.8), Color("8fe8ff"), Vector3(0, 25.0, 0), Vector3.ZERO, Vector3(0.7, 1.5, 0.7), 2.5)
	floater(crystal, 0.4)
	spinner(crystal, 40)
	var ring := Art.node(n, "Ring", Vector3(0, 13.0, 0))
	Art.part(ring, Art.torus(4.6, 4.9), Color("ff9fd8"), Vector3.ZERO, Vector3(8, 0, 0), Vector3.ONE, 1.8, false)
	for i in 6:
		var a := i * TAU / 6
		Art.part(ring, Art.box(Vector3(0.4, 0.4, 0.4)), Color("fff3b0"), Vector3(cos(a) * 4.75, 0, sin(a) * 4.75), Vector3(45, 45, 0), Vector3.ONE, 2.5, false)
	spinner(ring, 18)
	# Entrance
	Art.part(n, Art.box(Vector3(2.6, 3.0, 0.3)), Color("5a4a8a"), Vector3(0, 1.5, 3.55))
	Art.part(n, Art.cyl(1.3, 1.3, 0.3), Color("5a4a8a"), Vector3(0, 3.0, 3.55), Vector3(90, 0, 0))
	Art.part(n, Art.box(Vector3(2.1, 2.8, 0.32)), Color("7cc8ff"), Vector3(0, 1.4, 3.56), Vector3.ZERO, Vector3.ONE, 0.9)
	Art.part(n, Art.box(Vector3(0.06, 2.8, 0.34)), Color("5a4a8a"), Vector3(0, 1.4, 3.57))
	for i in 3:
		Art.part(n, Art.box(Vector3(3.6 - i * 0.4, 0.15, 0.6)), Color("d8cfe8"), Vector3(0, 0.075 + i * 0.15, 4.3 - i * 0.35))
	for x in [-2.2, 2.2]:
		Art.part(n, Art.box(Vector3(0.9, 2.2, 0.08)), Color("ff8fb8"), Vector3(x, 3.4, 3.56))
		Art.part(n, Art.sphere(0.12), Color("ffd36b"), Vector3(x, 2.35, 3.62), Vector3.ZERO, Vector3.ONE, 2.0, false)
	Art.light(n, Vector3(0, 2.5, 5.0), Color("9fd8ff"), 2.0, 7.0)
	sign_board(c + Vector3(0, 5.0, 3.75), "Spellwork Tower", Color("f1e8ff"), 40)
	Art.ambient(n, Vector3(0, 3, 4.5), Vector3(3, 2, 1), Color("c8e8ff"), 20, "sparkle", 0.2, 2.5)
	Art.collider(self, Vector3(8.2, 5, 7.2), c + Vector3(0, 2.5, 0))


# =============================================================== TOWER
func _build_tower() -> void:
	env = {
		"top": Vector3(0.08, 0.06, 0.2), "mid": Vector3(0.2, 0.14, 0.38), "horizon": Vector3(0.4, 0.28, 0.5),
		"ambient": Color("f0d8c8"), "ambient_energy": 0.34, "sun_color": Color("fff0e0"), "sun_energy": 0.7,
		"sun_rot": Vector3(-65, -20, 0), "fog": Color("3a2c55"), "fog_density": 0.0,
	}
	cam_min = Vector2(-7, -8.5)
	cam_max = Vector2(7, 10.5)
	spawns = {"entrance": Vector3(0, 0, 12.2), "stairs": Vector3(0, 0, -7.8)}
	ground_plane(Vector2(200, 200), Art.mat(Color("2a1f40")), -0.05)
	slab(Vector3(26, 0.1, 29), Vector3(0, 0.0, 0), Art.ground_mat(Color("d8a276"), Color("c68d62"), 2, 0.9, Color("7a4e32"), "planks", 3.5))
	var rug := Art.ground_mat(Color("ffb3d1"), Color("ffa3c6"), 0, 1.3, Color(0.55, 0.5, 0.58), "fabric", 1.5)
	slab(Vector3(8, 0.03, 4), Vector3(2, 0.06, 10), rug)
	slab(Vector3(22, 0.03, 9), Vector3(0, 0.06, 0), Art.ground_mat(Color("93b0e3"), Color("839fd6"), 1, 0.7, Color("6d88c0"), "fabric", 1.5))
	var wall := Color("d9c9f2")
	# North, west, east walls (cutaway: no south wall so the camera can see in)
	Art.part(self, Art.box(Vector3(26.6, 6, 0.6)), wall, Vector3(0, 3, -14.8))
	for x in [-13.3, 13.3]:
		Art.part(self, Art.box(Vector3(0.6, 6, 30)), wall, Vector3(x, 3, 0))
		Art.collider(self, Vector3(0.6, 6, 30), Vector3(x, 3, 0))
	Art.collider(self, Vector3(26.6, 6, 0.6), Vector3(0, 3, -14.8))
	Art.part(self, Art.box(Vector3(26.6, 0.5, 0.4)), Color("b8a4e0"), Vector3(0, 0.25, 14.6))
	Art.collider(self, Vector3(11.5, 2, 0.4), Vector3(-7.7, 1, 14.6))
	Art.collider(self, Vector3(11.5, 2, 0.4), Vector3(7.7, 1, 14.6))
	for x in [-9, -3, 3, 9]:
		for z in [-14.45]:
			batch.add(Art.box(Vector3(2.2, 2.6, 0.1)), Color("8f78d0"), Vector3(x, 3.4, z))
			batch.add(Art.box(Vector3(1.9, 2.3, 0.12)), Color("3a3f8a"), Vector3(x, 3.4, z + 0.01), Vector3.ZERO, Vector3.ONE, 0.8)
			for i in 4:
				batch.add(Art.sphere(0.04), Color("fff8d0"), Vector3(x - 0.7 + i * 0.45, 3.0 + (i % 2) * 0.9, z + 0.08), Vector3.ZERO, Vector3.ONE, 3.0)
	for z in [-9.0, 0.0, 9.0]:
		for x in [-12.95, 12.95]:
			batch.add(Art.box(Vector3(0.12, 2.4, 2.0)), Color("3a3f8a"), Vector3(x, 3.4, z), Vector3.ZERO, Vector3.ONE, 0.8)
	# Bookshelves with glowing magic tomes
	for data in [[Vector3(-12.5, 0, -2), 90], [Vector3(-12.5, 0, 3), 90], [Vector3(12.5, 0, -2), -90], [Vector3(12.5, 0, 6), -90]]:
		_bookshelf(data[0], data[1])
	# Divider with the magic ward
	for x in [-7.75, 7.75]:
		Art.part(self, Art.box(Vector3(10.5, 2.4, 0.5)), Color("c9b6ec"), Vector3(x, 1.2, -6))
		Art.collider(self, Vector3(10.5, 2.4, 0.5), Vector3(x, 1.2, -6))
	for x in [-2.6, 2.6]:
		Art.part(self, Art.cyl(0.35, 0.4, 3.2), Color("8f78d0"), Vector3(x, 1.6, -6))
		Art.part(self, Art.sphere(0.3), Color("c9a6ff"), Vector3(x, 3.5, -6), Vector3.ZERO, Vector3.ONE, 2.0)
	if Game.state["quest"] < 7:
		var ward := Art.part(self, Art.box(Vector3(4.8, 3.2, 0.2)), Color(0.75, 0.45, 1.0, 0.45), Vector3(0, 1.6, -6), Vector3.ZERO, Vector3.ONE, 1.2, false)
		ward.name = "Ward"
		Art.ambient(self, Vector3(0, 1.6, -6), Vector3(2.3, 1.5, 0.2), Color("e0b8ff"), 30, "sparkle", 0.22, 1.5)
		Art.collider(self, Vector3(4.8, 3.2, 0.5), Vector3(0, 1.6, -6)).name = "WardBody"
		add_interactable("ward", Vector3(0, 0, -5.2), 1.6, "Inspect the magic ward")
	# Stairs up to the rooftop
	for i in 6:
		Art.part(self, Art.box(Vector3(4, 0.35 * (i + 1), 0.9)), Color("d8cfe8"), Vector3(0, 0.175 * (i + 1), -9.5 - i * 0.9))
	Art.collider(self, Vector3(4.2, 2.2, 5.6), Vector3(0, 1.1, -12.4))
	Art.label3d(self, "Rooftop", Vector3(0, 3.4, -11), 64, Color("fff3c4"))
	add_interactable("stairs", Vector3(0, 0, -8.6), 1.3, "", true)
	# Office desks with glowing screens
	for x in [-8.5, -3.5, 3.5, 8.5]:
		for z in [-3.2, 2.2]:
			_desk(Vector3(x, 0, z))
	# Lobby: reception desk, sofa, plants, floating candles
	Art.part(self, Art.box(Vector3(4.2, 1.1, 1.1)), Color("c98a5c"), Vector3(-5, 0.55, 9.2))
	Art.part(self, Art.box(Vector3(4.4, 0.12, 1.3)), Color("f1e3ee"), Vector3(-5, 1.15, 9.2))
	Art.part(self, Art.sphere(0.12), Color("ffd36b"), Vector3(-4, 1.3, 9.4), Vector3.ZERO, Vector3.ONE, 2.0)
	Art.collider(self, Vector3(4.2, 1.2, 1.1), Vector3(-5, 0.6, 9.2))
	sign_board(Vector3(-5, 0.6, 9.8), "Reception", Color("fff4e0"), 30)
	var sofa := Art.node(self, "Sofa", Vector3(6, 0, 11.5))
	Art.part(sofa, Art.box(Vector3(3, 0.5, 1.1)), Color("9d86e8"), Vector3(0, 0.35, 0))
	Art.part(sofa, Art.box(Vector3(3, 0.8, 0.3)), Color("9d86e8"), Vector3(0, 0.8, -0.45))
	for x in [-1.4, 1.4]:
		Art.part(sofa, Art.box(Vector3(0.3, 0.7, 1.1)), Color("8a72d8"), Vector3(x, 0.5, 0))
	Art.collider(self, Vector3(3, 1, 1.1), Vector3(6, 0.5, 11.5))
	for p in [Vector3(-11.8, 0, 13), Vector3(11.8, 0, 13), Vector3(-11.8, 0, -5), Vector3(11.8, 0, -5), Vector3(-8.5, 0, -13.5), Vector3(8.5, 0, -13.5)]:
		_plant(p)
	for i in 10:
		var cn := Art.node(self, "Candle", Vector3(randf_range(-11, 11), randf_range(3.6, 4.6), randf_range(-12, 12)))
		Art.part(cn, Art.cyl(0.07, 0.07, 0.3), Color("fff4e0"), Vector3.ZERO, Vector3.ZERO, Vector3.ONE, 0.0, false)
		Art.part(cn, Art.sphere(0.07), Color("ffcf6b"), Vector3(0, 0.22, 0), Vector3.ZERO, Vector3(1, 1.5, 1), 4.0, false)
		floater(cn, 0.2)
	for p in [Vector3(-6, 3.6, 9), Vector3(6, 3.6, 9), Vector3(-6, 3.6, -1), Vector3(6, 3.6, -1), Vector3(0, 3.6, -10)]:
		Art.light(self, p, Color("ffd9a8"), 1.3, 8.0)
	# Water cooler
	var wc := Art.node(self, "Cooler", Vector3(11.5, 0, 1))
	Art.part(wc, Art.box(Vector3(0.6, 1.0, 0.6)), Color("f0f0f8"), Vector3(0, 0.5, 0))
	Art.part(wc, Art.cyl(0.25, 0.25, 0.6), Color(0.6, 0.85, 1.0, 0.7), Vector3(0, 1.3, 0), Vector3.ZERO, Vector3.ONE, 0.5)
	Art.collider(self, Vector3(0.6, 1.5, 0.6), Vector3(11.5, 0.7, 1))

	add_interactable("exit", Vector3(0, 0, 14.3), 1.6, "", true)
	shard("s4", Vector3(11.3, 0, -4.2))
	shard("s5", Vector3(-11.3, 0, 12.3))

	add_npc("dot", Models.dragon(), Vector3(-5, 0, 8.1), 0, "Talk to Dot", 2.2)
	add_npc("fern", Models.humanoid({"robe": Color("5fc9a8"), "hair": Color("c9703a"), "hair_style": "bun",
		"extras": ["ears", "glasses", "papers"], "accent": Color("ffe6a0")}), Vector3(10.5, 0, 4.5), -120, "Talk to Fern")
	add_npc("ghost", Models.ghost(), Vector3(5, 0, -4.8), 200, "Talk to Boo-b")

	critter_spawns = []
	var office := Rect2(-10.5, -4.8, 21, 9.4)
	var gremlin_types := ["paper", "coffee", "printer"]
	for i in 3:
		var uid := "g%d" % (i + 1)
		if not Game.flag("beat_" + uid) and Game.state["quest"] >= 5:
			critter_spawns.append({"id": gremlin_types[i], "pos": Vector3(-7 + i * 7, 0, -0.5 + (i % 2) * 2), "area": office, "uid": uid, "elite": true})
	for i in 3:
		critter_spawns.append({"id": Game.OFFICE_POOL.pick_random(), "pos": Vector3(-8 + i * 8, 0, 3.8), "area": office})
	if Game.state["quest"] == 7:
		add_interactable("printer_arena", Vector3(0, 0, -3.8), 3.2, "", true)


func _desk(p: Vector3) -> void:
	batch.add_kit("furniture/table_medium_long", p, 0.0, 0.72)
	batch.add(Art.box(Vector3(0.9, 0.6, 0.08)), Color("4a4a60"), p + Vector3(0, 1.1, -0.3))
	batch.add(Art.box(Vector3(0.8, 0.5, 0.09)), [Color("8ff0ff"), Color("ffc2e0"), Color("c3ffb0")][int(abs(p.x + p.z)) % 3], p + Vector3(0, 1.1, -0.29), Vector3.ZERO, Vector3.ONE, 1.4)
	batch.add_kit("furniture/chair_C", p + Vector3(0, 0, 1.0), 180.0, 0.72)
	batch.add_kit("furniture/book_set", p + Vector3(0.7, 0.72, 0.1), 20.0, 0.8)
	Art.collider(self, Vector3(2.2, 1, 1.4), p + Vector3(0, 0.5, 0))


func _plant(p: Vector3) -> void:
	var h := absi(int(p.x * 3.0 + p.z * 5.0))
	batch.add_kit(["furniture/cactus_medium_A", "furniture/cactus_medium_B", "furniture/lamp_standing"][h % 3], p, float(h % 360), 1.1 if h % 3 < 2 else 0.8)
	Art.collider_round(self, 0.35, 1.0, p)


func _bookshelf(p: Vector3, rot_y: float) -> void:
	var n := Art.node(self, "Shelf", p)
	n.rotation_degrees.y = rot_y
	Art.part(n, Art.box(Vector3(2.4, 3.0, 0.5)), Color("a87a5c"), Vector3(0, 1.5, 0))
	var cols := [Color("ff8fb8"), Color("7cc8ff"), Color("ffd36b"), Color("9d86e8"), Color("7cff9a")]
	for row in 3:
		for i in 7:
			var glow := 1.2 if (i + row) % 5 == 0 else 0.0
			Art.part(n, Art.box(Vector3(0.22, 0.6, 0.38)), cols[(i + row * 2) % 5], Vector3(-0.9 + i * 0.3, 0.55 + row * 0.9, 0.08), Vector3(0, 0, (i % 3 - 1) * 4.0), Vector3.ONE, glow, false)
	Art.collider(self, Vector3(2.4, 3, 0.6), p + Vector3(0, 1.5, 0), rot_y)


# ============================================================= ROOFTOP
func _build_roof() -> void:
	env = {
		"top": Vector3(0.05, 0.04, 0.18), "mid": Vector3(0.16, 0.12, 0.36), "horizon": Vector3(0.55, 0.32, 0.55),
		"ambient": Color("a6b8ff"), "ambient_energy": 0.35, "sun_color": Color("cfd8ff"), "sun_energy": 0.8,
		"sun_rot": Vector3(-50, 30, 0), "fog": Color("2a2050"), "fog_density": 0.004,
	}
	cam_min = Vector2(-4, -3.5)
	cam_max = Vector2(4, 6.5)
	spawns = {"stairs": Vector3(0, 0, 6.8)}
	slab(Vector3(1, 1, 1), Vector3(0, -40, 0), Art.mat(Color.BLACK))
	var floor_mi := MeshInstance3D.new()
	floor_mi.mesh = Art.cyl(10, 10, 0.6, 48)
	floor_mi.material_override = Art.ground_mat(Color("c9bfe0"), Color("b5a9d2"), 1, 1.0, Color("7f74a0"), "flagstone", 6.0)
	floor_mi.position.y = -0.3
	add_child(floor_mi)
	Art.part(self, Art.cyl(10.2, 9.0, 3.0, 48), Color("8f78d0"), Vector3(0, -2.1, 0))
	for i in 28:
		var a := i * TAU / 28
		batch.add(Art.box(Vector3(1.9, 0.9, 0.4)), Color("b9a6e8"), Vector3(cos(a) * 9.8, 0.45, sin(a) * 9.8), Vector3(0, -rad_to_deg(a) + 90, 0))
		if i % 4 == 0:
			batch.add(Art.sphere(0.2), Color("ffd98a"), Vector3(cos(a) * 9.8, 1.1, sin(a) * 9.8), Vector3.ZERO, Vector3.ONE, 3.0)
	var ring := StaticBody3D.new()
	for i in 24:
		var a := i * TAU / 24
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = Vector3(2.8, 2, 1)
		cs.shape = bs
		cs.position = Vector3(cos(a) * 9.6, 1, sin(a) * 9.6)
		cs.rotation.y = -a + PI / 2
		ring.add_child(cs)
	add_child(ring)
	# The great clock face of Spellwork Tower
	var clock := Art.node(self, "BigClock", Vector3(0, 6.5, -12))
	Art.part(clock, Art.cyl(5.2, 5.2, 0.6, 48), Color("8f78d0"), Vector3.ZERO, Vector3(90, 0, 0))
	Art.part(clock, Art.cyl(4.7, 4.7, 0.62, 48), Color("fff4e0"), Vector3.ZERO, Vector3(90, 0, 0), Vector3.ONE, 0.5)
	Art.part(clock, Art.torus(4.6, 5.0), Color("ffd36b"), Vector3(0, 0, 0.3), Vector3(90, 0, 0), Vector3.ONE, 0.8)
	for i in 12:
		var a := i * TAU / 12
		Art.part(clock, Art.box(Vector3(0.25, 0.7, 0.1)), Color("5a4a8a"), Vector3(sin(a) * 4.0, cos(a) * 4.0, 0.35), Vector3(0, 0, -rad_to_deg(a)))
	var hands := Art.node(clock, "Hands", Vector3(0, 0, 0.4))
	Art.part(hands, Art.box(Vector3(0.25, 3.2, 0.08)), Color("5a4a8a"), Vector3(0, 1.4, 0))
	Art.part(hands, Art.box(Vector3(0.3, 2.2, 0.08)), Color("5a4a8a"), Vector3(0.8, 0.6, 0), Vector3(0, 0, -60))
	Art.light(self, Vector3(0, 5, -9), Color("fff0c0"), 1.5, 10)
	# Floating crystals and city lights far below
	for i in 8:
		var a := i * TAU / 8 + 0.3
		var cr := Art.part(self, Art.sphere(0.4), [Color("8fe8ff"), Color("ff9fd8")][i % 2], Vector3(cos(a) * 12.5, 2.5 + (i % 3), sin(a) * 12.5), Vector3.ZERO, Vector3(0.6, 1.4, 0.6), 2.5, false)
		floater(cr, 0.5)
	for i in 260:
		var a := randf() * TAU
		var r := randf_range(18, 70)
		batch.add(Art.box(Vector3(0.5, 0.5, 0.5)), [Color("ffe6a0"), Color("ffc2e0"), Color("bfe0ff")][i % 3], Vector3(cos(a) * r, randf_range(-32, -26), sin(a) * r), Vector3.ZERO, Vector3.ONE, 3.0)
	Art.ambient(self, Vector3(0, 3, 0), Vector3(9, 2, 9), Color("fff3a0"), 40, "sparkle", 0.2, 4.0)
	add_interactable("down", Vector3(0, 0, 8.6), 1.2, "", true)
	Art.part(self, Art.box(Vector3(2.4, 0.2, 1.4)), Color("5a4a8a"), Vector3(0, 0.02, 8.8))
	Art.label3d(self, "Stairs", Vector3(0, 1.4, 9.2), 48, Color("fff3c4"))
	add_npc("ghost_roof", Models.ghost(), Vector3(-3.2, 0, 5.5), 160, "Talk to Boo-b")
	if Game.state["quest"] >= 9:
		add_npc("clock_friend", Models.tiny_clock(), Vector3(0, 0, -4), 0, "Talk to the Tiny Clock")
	else:
		var boss := Models.monday()
		boss.scale = Vector3.ONE * 0.8
		add_npc("boss", boss, Vector3(0, 0, -4.2), 0, "Face the Monday Monster", 3.2)
		Art.light(self, Vector3(0, 2.5, -2.5), Color("ff6b8a"), 2.0, 7.0)


# ============================================================ INTERIORS
const INTERIOR_ENV := {
	"top": Vector3(0.08, 0.06, 0.2), "mid": Vector3(0.2, 0.14, 0.38), "horizon": Vector3(0.4, 0.28, 0.5),
	"ambient": Color("f5dcc8"), "ambient_energy": 0.3, "sun_color": Color("fff0e0"), "sun_energy": 0.5,
	"sun_rot": Vector3(-68, -20, 0), "fog": Color("3a2c55"), "fog_density": 0.0,
}


## A cutaway room: floor, back and side walls, a low front wall with a door gap.
func _room(w: float, d: float, wall: Color, floor_mat: Material, exit_id: String) -> void:
	env = INTERIOR_ENV
	cam_zoom = 0.72
	ground_plane(Vector2(200, 200), Art.mat(Color("2a1f40")), -0.05)
	slab(Vector3(w, 0.1, d), Vector3.ZERO, floor_mat)
	var hw := w / 2.0
	var hd := d / 2.0
	Art.part(self, Art.box(Vector3(w + 1.0, 4.4, 0.5)), wall, Vector3(0, 2.2, -hd - 0.25))
	Art.part(self, Art.box(Vector3(w + 1.0, 1.1, 0.55)), wall.darkened(0.15), Vector3(0, 0.55, -hd - 0.24))
	Art.collider(self, Vector3(w + 1.0, 4, 0.5), Vector3(0, 2, -hd - 0.25))
	for sx in [-1, 1]:
		Art.part(self, Art.box(Vector3(0.5, 4.4, d + 0.5)), wall, Vector3(sx * (hw + 0.25), 2.2, 0))
		Art.part(self, Art.box(Vector3(0.55, 1.1, d + 0.5)), wall.darkened(0.15), Vector3(sx * (hw + 0.24), 0.55, 0))
		Art.collider(self, Vector3(0.5, 4, d + 0.5), Vector3(sx * (hw + 0.25), 2, 0))
		var seg := hw - 1.3
		Art.part(self, Art.box(Vector3(seg, 0.5, 0.35)), wall.darkened(0.1), Vector3(sx * (1.3 + seg / 2), 0.25, hd + 0.1))
		Art.collider(self, Vector3(seg, 2, 0.35), Vector3(sx * (1.3 + seg / 2), 1, hd + 0.1))
	slab(Vector3(2.0, 0.03, 1.0), Vector3(0, 0.07, hd - 0.5), Art.ground_mat(Color("e56b6f"), Color("d45a60"), 0, 1.3, Color(0.55, 0.5, 0.58), "fabric", 1.2))
	add_interactable(exit_id, Vector3(0, 0, hd + 0.4), 1.1, "", true)
	spawns = {"door": Vector3(0, 0, hd - 1.8)}
	cam_min = Vector2(-maxf(0.0, hw - 6.0), -hd + 3.0)
	cam_max = Vector2(maxf(0.0, hw - 6.0), hd - 3.0)
	if cam_min.y > cam_max.y:
		cam_min.y = 0.0
		cam_max.y = 0.0


func _night_window(pos: Vector3, size := Vector2(1.8, 1.6)) -> void:
	batch.add(Art.box(Vector3(size.x + 0.25, size.y + 0.25, 0.1)), Color("fff4f8"), pos)
	batch.add(Art.box(Vector3(size.x, size.y, 0.12)), Color("3a3f8a"), pos + Vector3(0, 0, 0.01), Vector3.ZERO, Vector3.ONE, 0.8)
	for i in 4:
		batch.add(Art.sphere(0.035), Color("fff8d0"), pos + Vector3(-size.x * 0.35 + i * size.x * 0.23, -0.3 + (i % 2) * 0.55, 0.08), Vector3.ZERO, Vector3.ONE, 3.0)
	batch.add(Art.box(Vector3(0.06, size.y, 0.14)), Color("fff4f8"), pos + Vector3(0, 0, 0.02))


func _table(p: Vector3, top := Color("f1e3ee"), stools := 2) -> void:
	var h := absi(int(p.x * 3.0 + p.z * 7.0))
	batch.add_kit("cafe/table_round_A_small", p, float(h % 4) * 90.0, 0.9, "=" + top.to_html(false))
	# A teacup and a little cake on every table.
	batch.add(Art.cyl(0.09, 0.07, 0.12), Color("fff4f8"), p + Vector3(0.2, 0.96, 0.1))
	batch.add(Art.cyl(0.13, 0.13, 0.02), Color("ffc2e0"), p + Vector3(0.2, 0.9, 0.1))
	batch.add(Art.cyl(0.12, 0.12, 0.12), top.darkened(0.05) if top != Color("fff4e0") else Color("ffb3d1"), p + Vector3(-0.2, 0.96, -0.1))
	batch.add(Art.sphere(0.04), Color("e0405a"), p + Vector3(-0.2, 1.05, -0.1), Vector3.ZERO, Vector3.ONE, 0.3)
	for i in stools:
		var a := PI * 0.5 + i * TAU / stools
		var sp := p + Vector3(cos(a) * 1.05, 0, sin(a) * 1.05)
		batch.add_kit("cafe/chair_A" if i % 2 == 0 else "cafe/chair_B", sp, rad_to_deg(atan2(-cos(a), -sin(a))), 0.7)
	Art.collider_round(self, 0.75, 1.0, p)


func _hanging_lamp(p: Vector3, color := Color("ffd98a"), with_light := true) -> void:
	batch.add(Art.cyl(0.015, 0.015, 1.4), Color("5a4a7a"), p + Vector3(0, 0.7, 0))
	batch.add(Art.sphere(0.3, true), Color("c38bff"), p + Vector3(0, 0.05, 0))
	batch.add(Art.sphere(0.14), color, p + Vector3(0, -0.02, 0), Vector3.ZERO, Vector3.ONE, 3.0)
	if with_light:
		Art.light(self, p + Vector3(0, -0.4, 0), color, 0.8, 6.0)


func _build_home_in() -> void:
	_room(12, 10, Color("ffd9e6"), Art.ground_mat(Color("d8a276"), Color("c68d62"), 2, 0.9, Color("7a4e32"), "planks", 3.5), "exit_home")
	batch.add_kit("furniture/rug_oval_A", Vector3(0, 0.02, 0.8), 0.0, 1.4, "=#ffc9de")
	# Cozy bed, couch corner and pictures (KayKit furniture)
	batch.add_kit("furniture/bed_double_A", Vector3(-4.1, 0, -3.1), 0.0, 0.8, "=#ffd6e6")
	batch.add_kit("furniture/cabinet_small_decorated", Vector3(-2.3, 0, -4.4), 0.0, 0.75)
	batch.add_kit("furniture/lamp_table", Vector3(-5.6, 0, -4.4), 0.0, 0.6)
	batch.add_kit("furniture/couch_pillows", Vector3(-0.2, 0, 3.4), 180.0, 0.75, "=#c9b3f0")
	batch.add_kit("furniture/armchair_pillows", Vector3(2.4, 0, 2.6), -130.0, 0.75, "=#ffb8d0")
	batch.add_kit("furniture/table_low", Vector3(0, 0, 1.4), 0.0, 0.6)
	batch.add_kit("furniture/book_set", Vector3(0.3, 0.3, 1.4), 70.0, 0.8)
	batch.add_kit("furniture/pictureframe_large_B", Vector3(-4.1, 1.9, -4.9), 0.0, 0.8)
	batch.add_kit("furniture/pictureframe_medium", Vector3(-5.93, 2.0, -0.4), 90.0, 0.9)
	batch.add_kit("furniture/pictureframe_small_A", Vector3(-5.93, 2.1, 0.7), 90.0, 0.9)
	batch.add_kit("furniture/shelf_B_large_decorated", Vector3(-5.9, 1.9, -2.2), 90.0, 0.8)
	Art.collider(self, Vector3(2.2, 1, 1.1), Vector3(-0.2, 0.5, 3.4))
	Art.collider_round(self, 0.6, 1.0, Vector3(2.4, 0, 2.6))
	Art.collider(self, Vector3(2.2, 1, 3), Vector3(-4.1, 0.5, -3.1))
	add_interactable("bed", Vector3(-4.1, 0, -1.2), 1.6, "Take a cozy nap")
	# Fireplace
	var fp := Art.node(self, "Fireplace", Vector3(1.5, 0, -4.6))
	Art.part(fp, Art.box(Vector3(2.4, 2.2, 0.8)), Color("c9b6ec"), Vector3(0, 1.1, 0))
	Art.part(fp, Art.box(Vector3(1.4, 1.0, 0.82)), Color("3a2c4a"), Vector3(0, 0.5, 0.02))
	Art.part(fp, Art.box(Vector3(2.7, 0.2, 1.0)), Color("a893d8"), Vector3(0, 2.25, 0.05))
	for i in 3:
		Art.part(fp, Art.sphere(0.2 - i * 0.04), [Color("ff8a4c"), Color("ffb347"), Color("ffe27a")][i], Vector3(-0.2 + i * 0.2, 0.3 + i * 0.1, 0.35), Vector3.ZERO, Vector3(1, 1.6, 1), 3.5, false)
	Art.ambient(fp, Vector3(0, 0.5, 0.4), Vector3(0.4, 0.1, 0.1), Color("ffb347"), 14, "soft", 0.25, 1.0, Vector3(0, 0.8, 0))
	Art.light(fp, Vector3(0, 0.8, 1.2), Color("ffae6b"), 2.0, 7.0)
	Art.part(fp, Art.box(Vector3(0.4, 0.5, 0.05)), Color("fff4e0"), Vector3(-0.8, 2.65, 0.1), Vector3(0, 0, 5))
	Art.part(fp, Art.box(Vector3(0.35, 0.45, 0.05)), Color("ff9fc4"), Vector3(0.7, 2.6, 0.1), Vector3(0, 0, -6))
	Art.collider(self, Vector3(2.4, 2, 0.8), Vector3(1.5, 1, -4.6))
	add_interactable("photo", Vector3(1.5, 0, -3.4), 1.5, "Look at the photos")
	_night_window(Vector3(-1.4, 2.4, -4.93))
	_night_window(Vector3(4.2, 2.4, -4.93))
	# Table, teapot, kitchen corner
	_table(Vector3(3.4, 0, 0.8), Color("fff4e0"), 2)
	batch.add(Art.sphere(0.18), Color("7cc8ff"), Vector3(3.4, 1.02, 0.8))
	batch.add(Art.box(Vector3(2.6, 1.0, 0.9)), Color("fff4f8"), Vector3(-4.6, 0.5, 2.6))
	batch.add(Art.box(Vector3(2.7, 0.1, 1.0)), Color("c98a5c"), Vector3(-4.6, 1.05, 2.6))
	batch.add(Art.cyl(0.25, 0.22, 0.3), Color("ff8fb8"), Vector3(-5.1, 1.25, 2.6))
	Art.collider(self, Vector3(2.6, 1, 0.9), Vector3(-4.6, 0.5, 2.6))
	_bookshelf(Vector3(5.7, 0, -1.6), -90)
	# Mochi's cushion
	batch.add(Art.cyl(0.55, 0.6, 0.18), Color("c3a6ff"), Vector3(-1.2, 0.09, -1.4))
	for p in [Vector3(-5.4, 0, -4.4), Vector3(5.4, 0, 3.8)]:
		_plant(p)
	_hanging_lamp(Vector3(0, 3.4, 0.5))
	spawns["bed"] = Vector3(-2.2, 0, -1.2)


func _build_cafe_in() -> void:
	_room(14, 10, Color("fff1dc"), Art.ground_mat(Color("ffe0cc"), Color("f7ccb5"), 1, 1.0, Color("c9927a"), "tiles", 3.0), "exit_cafe")
	# Counter
	Art.part(self, Art.box(Vector3(8, 1.1, 1.0)), Color("c98a5c"), Vector3(0, 0.55, -2.4))
	Art.part(self, Art.box(Vector3(8.2, 0.12, 1.2)), Color("fff4e0"), Vector3(0, 1.15, -2.4))
	for i in 8:
		Art.part(self, Art.box(Vector3(0.9, 0.9, 0.05)), [Color("ff9fc4"), Color("ffffff")][i % 2], Vector3(-3.5 + i, 0.55, -1.88), Vector3.ZERO, Vector3.ONE, 0.0, false)
	Art.collider(self, Vector3(8, 1.2, 1.0), Vector3(0, 0.6, -2.4))
	# Pastry case with muffins
	Art.part(self, Art.box(Vector3(2.0, 0.6, 0.8)), Color(0.85, 0.95, 1.0, 0.45), Vector3(-2.3, 1.5, -2.4), Vector3.ZERO, Vector3.ONE, 0.3, false)
	for i in 4:
		Art.part(self, Art.sphere(0.13), Color("f0a050"), Vector3(-3.0 + i * 0.45, 1.34, -2.4), Vector3.ZERO, Vector3(1, 0.8, 1), 0.0, false)
		Art.part(self, Art.sphere(0.04), Color("e0405a"), Vector3(-3.0 + i * 0.45, 1.46, -2.4), Vector3.ZERO, Vector3.ONE, 0.3, false)
	# The magical coffee cauldron
	var caul := Art.node(self, "Cauldron", Vector3(2.8, 0, -4.1))
	Art.part(caul, Art.sphere(0.7), Color("4a3a5a"), Vector3(0, 0.65, 0), Vector3.ZERO, Vector3(1, 0.85, 1))
	Art.part(caul, Art.cyl(0.6, 0.6, 0.08), Color("c98a5c"), Vector3(0, 1.2, 0), Vector3.ZERO, Vector3.ONE, 1.2)
	Art.ambient(caul, Vector3(0, 1.3, 0), Vector3(0.3, 0.05, 0.3), Color(1, 1, 1, 0.7), 12, "soft", 0.4, 2.0, Vector3(0, 0.9, 0))
	Art.light(caul, Vector3(0, 1.8, 0.8), Color("ffcf8a"), 1.2, 5.0)
	# Shelves of glowing jars and the menu board
	for row in 2:
		batch.add(Art.box(Vector3(4.4, 0.1, 0.5)), Color("a87a5c"), Vector3(-2.5, 2.0 + row * 0.9, -4.7))
		for i in 7:
			batch.add(Art.cyl(0.14, 0.14, 0.4), [Color("ff8fb8"), Color("8fe8ff"), Color("ffe27a"), Color("9fffb8")][(i + row) % 4], Vector3(-4.3 + i * 0.6, 2.27 + row * 0.9, -4.65), Vector3.ZERO, Vector3.ONE, 1.4)
	sign_board(Vector3(2.8, 3.0, -4.9), "Muffin 8  Tea 10  Latte 5", Color("3a3050"), 30)
	for t in [Vector3(-4.2, 0, 1.4), Vector3(0, 0, 0.5), Vector3(4.2, 0, 1.2)]:
		_table(t, Color("fff4e0"), 2)
	for x in [-4.0, 0.0, 4.0]:
		_hanging_lamp(Vector3(x, 3.6, 0.8), Color("ffd98a"), x == 0.0)
	_night_window(Vector3(-6.97, 2.4, 0.5), Vector2(1.6, 1.4))
	for p in [Vector3(-6.3, 0, -4.3), Vector3(6.3, 0, 3.8), Vector3(-6.3, 0, 3.8)]:
		_plant(p)
	var bree := Models.humanoid({"robe": Color("ffb3a0"), "hair": Color("8fe0c8"), "hair_style": "bun",
		"extras": ["wings", "apron", "flowers"], "accent": Color("ffd36b"), "scale": 0.9})
	add_npc("bree", bree, Vector3(-0.6, 0, -3.6), 0, "Talk to Bree", 2.6)
	add_npc("gus", Models.humanoid({"robe": Color("5b8def"), "hair": Color("f0f0f0"), "hat": "witch", "hat_color": Color("e05a5a"),
		"hair_style": "none", "extras": ["beard"], "accent": Color("ffd36b"), "scale": 0.7}), Vector3(-4.2, 0.1, 2.5), 180, "Talk to Gus")
	add_npc("nyx", Models.humanoid({"robe": Color("6a4fb8"), "hair": Color("2b1f3a"), "hair_style": "bob",
		"extras": ["wings"], "accent": Color("ff6b8a")}), Vector3(4.2, 0, 2.3), 200, "Talk to Nyx")


func _build_library_in() -> void:
	_room(16, 12, Color("c9d6f2"), Art.ground_mat(Color("d8a276"), Color("c68d62"), 2, 0.9, Color("7a4e32"), "planks", 3.5), "exit_library")
	slab(Vector3(6, 0.03, 4), Vector3(0, 0.07, 1.0), Art.ground_mat(Color("b88af0"), Color("a97ce4"), 0, 1.3, Color(0.55, 0.5, 0.58), "fabric", 1.5))
	for x in [-5.6, -2.8, 2.8, 5.6]:
		_bookshelf(Vector3(x, 0, -5.6), 0)
	for z in [-3.0, 0.5, 3.5]:
		_bookshelf(Vector3(-7.6, 0, z), 90)
		_bookshelf(Vector3(7.6, 0, z), -90)
	# Professor Hoot's desk
	Art.part(self, Art.box(Vector3(3.2, 1.0, 1.2)), Color("8b5a3c"), Vector3(0, 0.5, -3.0))
	Art.part(self, Art.box(Vector3(3.4, 0.1, 1.4)), Color("c98a5c"), Vector3(0, 1.05, -3.0))
	Art.part(self, Art.box(Vector3(0.5, 0.08, 0.4)), Color("fff4e0"), Vector3(-0.8, 1.14, -3.0), Vector3(0, 15, 0))
	Art.part(self, Art.cyl(0.06, 0.06, 0.25), Color("fff4e0"), Vector3(1.1, 1.22, -3.0))
	Art.part(self, Art.sphere(0.06), Color("ffcf6b"), Vector3(1.1, 1.4, -3.0), Vector3.ZERO, Vector3(1, 1.5, 1), 4.0, false)
	Art.collider(self, Vector3(3.2, 1, 1.2), Vector3(0, 0.5, -3.0))
	var hoot := Models.owl()
	hoot.scale = Vector3.ONE * 1.3
	add_npc("hoot", hoot, Vector3(0, 0, -4.2), 0, "Talk to Professor Hoot", 2.6)
	# Globe, reading tables, floating books
	var globe := Art.node(self, "Globe", Vector3(-4.5, 0, -1.5))
	Art.part(globe, Art.cyl(0.08, 0.3, 1.0), Color("8b5a3c"), Vector3(0, 0.5, 0))
	var g := Art.part(globe, Art.sphere(0.5), Color("7cc8ff"), Vector3(0, 1.5, 0), Vector3(0, 0, 20), Vector3.ONE, 0.4)
	spinner(g, 20)
	Art.part(globe, Art.torus(0.52, 0.58), Color("ffd36b"), Vector3(0, 1.5, 0), Vector3(90, 0, 20))
	Art.collider_round(self, 0.5, 1.5, Vector3(-4.5, 0, -1.5))
	_table(Vector3(4.5, 0, 1.5), Color("c98a5c"), 2)
	_table(Vector3(-4.0, 0, 3.0), Color("c98a5c"), 2)
	for i in 9:
		var book := Art.part(self, Art.box(Vector3(0.4, 0.5, 0.12)), [Color("ff8fb8"), Color("7cc8ff"), Color("ffd36b"), Color("9fffb8")][i % 4],
			Vector3(randf_range(-6, 6), randf_range(2.6, 3.8), randf_range(-4, 3)), Vector3(randf() * 40, randf() * 360, randf() * 30), Vector3.ONE, 0.6, false)
		floater(book, 0.25)
		spinner(book, randf_range(-30, 30))
	Art.ambient(self, Vector3(0, 2.5, 0), Vector3(7, 1.5, 5), Color("c8e0ff"), 30, "sparkle", 0.18, 3.0)
	for p in [Vector3(-4, 3.8, -1), Vector3(4, 3.8, -1), Vector3(0, 3.8, 3)]:
		Art.light(self, p, Color("ffe0b0"), 1.2, 8.0)
	shard("s3", Vector3(6.4, 0, -4.2))


func _build_boutique_in() -> void:
	_room(12, 9, Color("f1dcff"), Art.ground_mat(Color("fff2fa"), Color("f7e2f0"), 1, 1.1, Color("d6b0cc"), "tiles", 2.4), "exit_boutique")
	slab(Vector3(4, 0.03, 3), Vector3(0, 0.07, 0.8), Art.ground_mat(Color("ff9fc4"), Color("ff8fb8"), 0, 1.3, Color(0.55, 0.5, 0.58), "fabric", 1.2))
	# Clothes racks
	for rack in [[Vector3(-3.8, 0, -3.3), [Color("7cc8ff"), Color("ffd36b"), Color("ff8fb8"), Color("9fffb8"), Color("c38bff")]],
			[Vector3(-3.8, 0, 0.8), [Color("ff6b8a"), Color("fff4e0"), Color("5fc9a8"), Color("ffb347"), Color("8f6ee8")]]]:
		var p: Vector3 = rack[0]
		batch.add(Art.cyl(0.04, 0.04, 2.6), Color("c9a6ff"), p + Vector3(0, 1.8, 0), Vector3(0, 0, 90))
		for sx in [-1.25, 1.25]:
			batch.add(Art.cyl(0.04, 0.05, 1.8), Color("c9a6ff"), p + Vector3(sx, 0.9, 0))
		var cols: Array = rack[1]
		for i in cols.size():
			batch.add(Art.cyl(0.08, 0.32, 1.0), cols[i], p + Vector3(-1.0 + i * 0.5, 1.2, 0))
		Art.collider(self, Vector3(2.6, 2, 0.5), p + Vector3(0, 1, 0))
	# Mannequins and a hat stand
	for data in [[Vector3(1.5, 0, 1.8), Color("ff8fb8")], [Vector3(3.5, 0, 1.8), Color("7cc8ff")]]:
		var m := Art.node(self, "Mannequin", data[0])
		Art.part(m, Art.cyl(0.05, 0.3, 0.2), Color("c9a6ff"), Vector3(0, 0.1, 0))
		Art.part(m, Art.cyl(0.15, 0.45, 1.1), data[1], Vector3(0, 0.75, 0))
		Art.part(m, Art.sphere(0.2), Color("f4e8ff"), Vector3(0, 1.5, 0))
		Art.part(m, Art.cyl(0.0, 0.22, 0.45), data[1].darkened(0.2), Vector3(0, 1.85, 0))
		Art.collider_round(self, 0.4, 1.5, data[0])
	# The magic mirror
	var mirror := Art.node(self, "Mirror", Vector3(3.5, 0, -4.15))
	Art.part(mirror, Art.box(Vector3(1.8, 2.8, 0.2)), Color("ffd36b"), Vector3(0, 1.6, 0), Vector3.ZERO, Vector3.ONE, 0.4)
	Art.part(mirror, Art.box(Vector3(1.5, 2.5, 0.22)), Color("d8ecff"), Vector3(0, 1.6, 0.01), Vector3.ZERO, Vector3.ONE, 0.9)
	Art.part(mirror, Art.sphere(0.2), Color("ff8fb8"), Vector3(0, 3.1, 0.1), Vector3.ZERO, Vector3.ONE, 1.5)
	Art.ambient(mirror, Vector3(0, 1.6, 0.3), Vector3(0.7, 1.2, 0.1), Color("fff3b0"), 12, "sparkle", 0.2, 2.0)
	Art.collider(self, Vector3(1.8, 3, 0.4), Vector3(3.5, 1.5, -4.15))
	add_interactable("mirror", Vector3(3.5, 0, -2.9), 1.5, "Try on outfits")
	# Counter with Madame Velour
	Art.part(self, Art.box(Vector3(2.6, 1.0, 0.9)), Color("c38bff"), Vector3(-0.8, 0.5, -3.1))
	Art.part(self, Art.box(Vector3(2.8, 0.1, 1.0)), Color("fff0f8"), Vector3(-0.8, 1.05, -3.1))
	Art.collider(self, Vector3(2.6, 1, 0.9), Vector3(-0.8, 0.5, -3.1))
	add_npc("velour", Models.humanoid({"robe": Color("e05aa8"), "hair": Color("e8e8f0"), "hat": "circlet",
		"hair_style": "long", "extras": ["ears", "cape"], "accent": Color("ffd36b")}), Vector3(-0.8, 0, -4.1), 0, "Talk to Madame Velour", 2.4)
	for p in [Vector3(-5.4, 0, -3.9), Vector3(5.4, 0, 3.4)]:
		_plant(p)
	_hanging_lamp(Vector3(0, 3.4, 0), Color("ffc2e0"))
	_night_window(Vector3(0.8, 2.6, -4.43), Vector2(1.4, 1.2))
