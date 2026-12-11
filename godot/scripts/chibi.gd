class_name Chibi
extends ModelAnim
## A hand-built villager in a cozy life-sim style: big round head with
## sparkly eyes, a tiny rounded body, sculpted hair and role outfits.
## Animated procedurally: walk, idle, blink, wand swings, casting, a dodge
## roll, flinch, faint and cheer. Understands the action names the player
## sends (they come from the old rigged models), see action().
##
## spec: skin, robe, accent, hair, girl, hair_style, hat, hat_color,
## extras (Array: wings, flowers, bow, ears, glasses, beard, apron, tie, cape,
## tail_fin, briefcase, papers), weapon (wand|flower_wand|daggers|""), scale.

const DEFAULT_SKIN := Color("ffdcc6")
const EYE := Color("3b2a4a")
const BLUSH := Color("ff9fb6")

var spec := {}
var _body: Node3D
var _headn: Node3D
var _shoulders: Array[Node3D] = []
var _hips: Array[Node3D] = []
var _eye_nodes: Array[Node3D] = []
var _act := ""
var _act_t := 0.0
var _act_dur := 0.5
var _hold := false
var _blink_t := 2.0
var _walk := 0.0
var _flip := 1.0


static func make(s: Dictionary) -> Chibi:
	var c := Chibi.new()
	c.spec = s
	c.height = 1.55 * float(s.get("scale", 1.0))
	return c


func _ready() -> void:
	_t = randf() * 10.0
	_build()
	scale = Vector3.ONE * float(spec.get("scale", 1.0))
	Art.outline(self, 0.016)


# =================================================================== build
func _p(parent: Node3D, mesh: Mesh, col: Color, pos := Vector3.ZERO, rot := Vector3.ZERO, scl := Vector3.ONE, emit := 0.0) -> MeshInstance3D:
	return Art.part(parent, mesh, col, pos, rot, scl, emit)


func _build() -> void:
	var skin: Color = spec.get("skin", DEFAULT_SKIN)
	var robe: Color = spec.get("robe", Color("8f6ee8"))
	var accent: Color = spec.get("accent", Color("ffd36b"))
	var girl: bool = spec.get("girl", true)
	var extras: Array = spec.get("extras", [])
	var shoes: Color = spec.get("shoes", robe.darkened(0.45).lerp(Color("6a4468"), 0.5))
	# The body pivots around its middle so it can roll and lean.
	_body = Art.node(self, "Body", Vector3(0, 0.55, 0))

	# Legs and shoes (or a mermaid tail).
	if extras.has("tail_fin"):
		_p(_body, Art.cyl(0.17, 0.08, 0.42), robe, Vector3(0, -0.33, 0))
		for s in [-1, 1]:
			_p(_body, Art.sphere(0.13), accent, Vector3(0.1 * s, -0.53, 0.04), Vector3(0, 0, 30 * s), Vector3(1.3, 0.4, 0.8))
	else:
		for s in [-1, 1]:
			var hip := Art.node(_body, "HipL" if s < 0 else "HipR", Vector3(0.085 * s, -0.33, 0))
			_p(hip, Art.capsule(0.062, 0.2), skin.darkened(0.04), Vector3(0, -0.08, 0))
			_p(hip, Art.sphere(0.085), shoes, Vector3(0, -0.19, 0.035), Vector3.ZERO, Vector3(1.0, 0.72, 1.4))
			_hips.append(hip)

	# Outfit.
	if girl:
		# An A-line dress with a soft hem and a collar.
		_p(_body, Art.cyl(0.16, 0.31, 0.4), robe, Vector3(0, -0.2, 0))
		_p(_body, Art.torus(0.25, 0.32), robe.lightened(0.35), Vector3(0, -0.39, 0), Vector3.ZERO, Vector3(1, 0.7, 1))
	else:
		_p(_body, Art.cyl(0.17, 0.2, 0.15), robe.darkened(0.3), Vector3(0, -0.28, 0))
		_p(_body, Art.cyl(0.16, 0.23, 0.3), robe, Vector3(0, -0.1, 0))
	_p(_body, Art.sphere(0.18), robe, Vector3(0, 0.04, 0), Vector3.ZERO, Vector3(1.0, 0.95, 0.85))
	_p(_body, Art.torus(0.07, 0.11), accent.lightened(0.3), Vector3(0, 0.17, 0.0), Vector3(8, 0, 0), Vector3(1, 0.7, 1))
	if extras.has("apron"):
		_p(_body, Art.box(Vector3(0.28, 0.36, 0.03)), Color("fffaf5"), Vector3(0, -0.13, 0.2), Vector3(-14, 0, 0))
	if extras.has("tie"):
		_p(_body, Art.box(Vector3(0.05, 0.18, 0.03)), Color("e05a7a"), Vector3(0, 0.04, 0.17), Vector3(-10, 0, 0))
	if extras.has("cape"):
		_p(_body, Art.box(Vector3(0.36, 0.48, 0.03)), accent, Vector3(0, -0.08, -0.19), Vector3(12, 0, 0))
	if extras.has("wings"):
		var wings := Art.node(_body, "Wings", Vector3(0, 0.08, -0.18))
		for s in [-1, 1]:
			var w := Art.node(wings, "WingL" if s < 0 else "WingR")
			_p(w, Art.sphere(0.2), Color(0.82, 0.95, 1.0, 0.55), Vector3(0.2 * s, 0.12, -0.03), Vector3(0, 0, 35 * s), Vector3(0.9, 1.4, 0.1), 0.6)
			_p(w, Art.sphere(0.14), Color(1.0, 0.85, 0.95, 0.55), Vector3(0.17 * s, -0.12, -0.03), Vector3(0, 0, -30 * s), Vector3(0.9, 1.3, 0.1), 0.6)
		_wing_l = wings.get_node("WingL")
		_wing_r = wings.get_node("WingR")

	# Arms: short sleeves into round hands.
	for s in [-1, 1]:
		var sh := Art.node(_body, "ShoulderL" if s < 0 else "ShoulderR", Vector3(0.17 * s, 0.1, 0))
		sh.rotation.z = 0.22 * s
		_p(sh, Art.capsule(0.058, 0.22), robe, Vector3(0, -0.09, 0))
		var hand := Art.node(sh, "HandL" if s < 0 else "HandR", Vector3(0, -0.21, 0.01))
		_p(hand, Art.sphere(0.062), skin)
		_shoulders.append(sh)
		_add_held(hand, s)

	# Head.
	_headn = Art.node(_body, "Head", Vector3(0, 0.5, 0))
	var head_spec := spec.duplicate()
	head_spec["skin"] = skin
	_build_head(_headn, head_spec)
	height = 1.55


func _add_held(hand: Node3D, side: int) -> void:
	var weapon: String = spec.get("weapon", "")
	var extras: Array = spec.get("extras", [])
	match weapon:
		"wand", "flower_wand":
			if side > 0:
				var w := Art.node(hand, "Wand", Vector3(0, 0, 0.03))
				w.rotation_degrees.x = 70
				_p(w, Art.cyl(0.014, 0.018, 0.34), Color("a8744e"), Vector3(0, 0.12, 0))
				if weapon == "wand":
					_p(w, Art.sphere(0.055), Color("ffe27a"), Vector3(0, 0.3, 0), Vector3.ZERO, Vector3(1, 1, 0.5), 2.2)
				else:
					for i in 5:
						var a := i * TAU / 5
						_p(w, Art.sphere(0.03), Color("ff9fc8"), Vector3(cos(a) * 0.035, 0.3 + sin(a) * 0.035, 0), Vector3.ZERO, Vector3.ONE, 0.6)
					_p(w, Art.sphere(0.025), Color("ffe27a"), Vector3(0, 0.3, 0.01), Vector3.ZERO, Vector3.ONE, 1.5)
		"daggers":
			var d := Art.node(hand, "Dagger", Vector3(0, -0.02, 0.04))
			d.rotation_degrees.x = 80
			_p(d, Art.cyl(0.016, 0.016, 0.08), Color("7a4e32"), Vector3(0, 0.02, 0))
			_p(d, Art.box(Vector3(0.09, 0.025, 0.03)), Color("ffd36b"), Vector3(0, 0.07, 0))
			_p(d, Art.cyl(0.0, 0.03, 0.2), Color("d8e8f8"), Vector3(0, 0.18, 0), Vector3.ZERO, Vector3(1, 1, 0.4), 0.3)
	if side < 0 and extras.has("briefcase"):
		_p(hand, Art.box(Vector3(0.08, 0.2, 0.26)), Color("7a4a2e"), Vector3(0, -0.12, 0))
	if side < 0 and extras.has("papers"):
		_p(hand, Art.box(Vector3(0.18, 0.025, 0.22)), Color("fffaf5"), Vector3(0.05, -0.02, 0.1), Vector3(20, 0, 0))


func _build_head(head: Node3D, hs: Dictionary) -> void:
	var r := 0.36
	var skin: Color = hs["skin"]
	var hair: Color = hs.get("hair", Color("6b4a3a"))
	var girl: bool = hs.get("girl", true)
	var extras: Array = hs.get("extras", [])
	var accent: Color = hs.get("accent", Color("ffd36b"))
	_p(head, Art.sphere(r), skin, Vector3.ZERO, Vector3.ZERO, Vector3(1.05, 0.95, 1.0))
	# Ears (pointy for elves).
	for s in [-1, 1]:
		if extras.has("ears"):
			_p(head, Art.cyl(0.0, 0.065, 0.26), skin, Vector3(0.37 * s, 0.02, -0.02), Vector3(0, 0, -70 * s))
		else:
			_p(head, Art.sphere(0.06), skin, Vector3(0.37 * s, -0.02, 0), Vector3.ZERO, Vector3(0.6, 1, 0.8))
	# Eyes: tall ovals with two highlights, set into the face.
	for s in [-1, 1]:
		var e := Art.node(head, "EyeL" if s < 0 else "EyeR", Vector3(0.125 * s, -0.025, 0.325))
		e.rotation_degrees.y = 14 * s
		_p(e, Art.sphere(0.072), EYE, Vector3.ZERO, Vector3.ZERO, Vector3(0.78, 1.0, 0.32))
		_p(e, Art.sphere(0.027), Color.WHITE, Vector3(0.022 * s, 0.03, 0.02), Vector3.ZERO, Vector3.ONE, 0.9)
		_p(e, Art.sphere(0.012), Color.WHITE, Vector3(-0.018 * s, -0.03, 0.02), Vector3.ZERO, Vector3.ONE, 0.9)
		_eye_nodes.append(e)
		if girl:
			for i in 2:
				_p(e, Art.box(Vector3(0.045, 0.012, 0.012)), EYE, Vector3((0.05 + i * 0.016) * s, 0.065 - i * 0.024, 0.0),
					Vector3(0, 0, (38 - i * 26) * s))
		_p(head, Art.capsule(0.008, 0.06), hair.darkened(0.3), Vector3(0.125 * s, 0.1, 0.335), Vector3(0, 0, 90 + 10 * s))
		_p(head, Art.sphere(0.055), BLUSH, Vector3(0.21 * s, -0.115, 0.29), Vector3(0, 20 * s, 0), Vector3(1.4, 0.7, 0.3))
	# A tiny nose and a small happy mouth.
	_p(head, Art.sphere(0.016), skin.darkened(0.12), Vector3(0, -0.075, 0.352), Vector3.ZERO, Vector3(1.2, 0.8, 0.6))
	_p(head, Art.sphere(0.026), Color("b4486a"), Vector3(0, -0.145, 0.335), Vector3(-15, 0, 0), Vector3(1.5, 0.75, 0.35))
	_p(head, Art.sphere(0.014), Color("ff8aa8"), Vector3(0, -0.152, 0.344), Vector3.ZERO, Vector3(1.4, 0.6, 0.3))

	var style: String = hs.get("hair_style", "long" if girl else "short")
	if style != "none":
		# Cap and swept bangs that leave the face open.
		_p(head, Art.sphere(0.372), hair, Vector3(0, 0.1, -0.06), Vector3.ZERO, Vector3(1.04, 0.98, 1.0))
		for i in 3:
			var x := (i - 1) * 0.15
			_p(head, Art.sphere(0.13), hair, Vector3(x, 0.215 - absf(x) * 0.25, 0.265 - absf(x) * 0.18),
				Vector3(-25, 0, (i - 1) * -28), Vector3(1.25, 0.55, 0.6))
		for s in [-1, 1]:
			_p(head, Art.sphere(0.1), hair, Vector3(0.315 * s, 0.0, 0.1), Vector3(0, 0, 8 * s), Vector3(0.55, 1.4, 0.8))
		match style:
			"long":
				_p(head, Art.capsule(0.25, 0.7), hair, Vector3(0, -0.2, -0.2), Vector3(8, 0, 0), Vector3(1.18, 1.0, 0.6))
				for s in [-1, 1]:
					_p(head, Art.sphere(0.09), hair, Vector3(0.3 * s, -0.24, 0.1), Vector3(0, 0, 6 * s), Vector3(0.6, 2.0, 0.7))
			"twintails":
				for s in [-1, 1]:
					_p(head, Art.sphere(0.045), accent, Vector3(0.33 * s, 0.1, -0.14), Vector3.ZERO, Vector3.ONE, 0.2)
					var tail := [[Vector3(0.42, 0.0, -0.16), 0.12], [Vector3(0.45, -0.17, -0.17), 0.105], [Vector3(0.43, -0.32, -0.16), 0.08]]
					for seg in tail:
						var p: Vector3 = seg[0]
						_p(head, Art.sphere(seg[1]), hair, Vector3(p.x * s, p.y, p.z), Vector3.ZERO, Vector3(0.9, 1.15, 0.9))
			"pigtails":
				for s in [-1, 1]:
					_p(head, Art.sphere(0.11), hair, Vector3(0.38 * s, -0.12, -0.08), Vector3.ZERO, Vector3(0.9, 1.3, 0.9))
			"bob":
				for s in [-1, 1]:
					_p(head, Art.sphere(0.17), hair, Vector3(0.27 * s, -0.09, 0.0), Vector3.ZERO, Vector3(0.75, 1.0, 1.0))
				_p(head, Art.sphere(0.3), hair, Vector3(0, -0.07, -0.15), Vector3.ZERO, Vector3(1.15, 0.9, 0.85))
			"bun":
				_p(head, Art.sphere(0.14), hair, Vector3(0, 0.38, -0.12))
			"short":
				_p(head, Art.cyl(0.0, 0.06, 0.15), hair, Vector3(0.04, 0.44, 0.04), Vector3(-25, 0, -15))
				_p(head, Art.cyl(0.0, 0.05, 0.12), hair, Vector3(-0.07, 0.43, 0.07), Vector3(-30, 0, 20))
	if extras.has("glasses"):
		for s in [-1, 1]:
			_p(head, Art.torus(0.06, 0.078), Color("5a3a6a"), Vector3(0.125 * s, -0.025, 0.34), Vector3(90, 0, 0))
	if extras.has("beard"):
		_p(head, Art.cyl(0.24, 0.02, 0.5), Color("fffaf5"), Vector3(0, -0.36, 0.2), Vector3(14, 0, 0))
		for s in [-1, 1]:
			_p(head, Art.sphere(0.075), Color("fffaf5"), Vector3(0.07 * s, -0.12, 0.32), Vector3.ZERO, Vector3(1.4, 0.7, 0.8))
	if extras.has("flowers"):
		var cols := [Color("ff8fb8"), Color("ffe27a"), Color("ffffff"), Color("c3a6ff"), Color("8fe0c8")]
		for i in 6:
			var a := -1.2 + i * 0.48
			_p(head, Art.sphere(0.055), cols[i % 5], Vector3(sin(a) * 0.36, 0.3 + cos(a) * 0.05, cos(a) * 0.12 - 0.02), Vector3.ZERO, Vector3.ONE, 0.3)
	if girl and extras.has("bow"):
		var bow := Art.node(head, "Bow", Vector3(0.24, 0.3, -0.06))
		bow.rotation_degrees = Vector3(0, 20, 25)
		for s in [-1, 1]:
			_p(bow, Art.sphere(0.08), accent, Vector3(0.08 * s, 0, 0), Vector3(0, 0, 30 * s), Vector3(1.2, 0.8, 0.5))
		_p(bow, Art.sphere(0.035), accent.darkened(0.15))

	match String(hs.get("hat", "none")):
		"witch", "wizard":
			_witch_hat(head, hs.get("hat_color", Color("8f6ee8")), accent, 1.15 if hs.get("hat") == "wizard" else 1.0)
		"circlet":
			_p(head, Art.torus(0.33, 0.37), Color("ffd36b"), Vector3(0, 0.15, -0.01), Vector3(-14, 0, 0), Vector3.ONE, 0.3)
			_p(head, Art.sphere(0.045), Color("7ce8ff"), Vector3(0, 0.22, 0.36), Vector3.ZERO, Vector3.ONE, 1.5)
		"helmet":
			_p(head, Art.sphere(0.41, true), Color("c9cfe0"), Vector3(0, 0.04, -0.03))
			_p(head, Art.box(Vector3(0.05, 0.34, 0.05)), Color("e05a7a"), Vector3(0, 0.46, -0.05))
		"postman":
			_p(head, Art.cyl(0.25, 0.27, 0.13), Color("4a6fd0"), Vector3(0, 0.32, -0.01))
			_p(head, Art.cyl(0.27, 0.27, 0.02), Color("2b3f8a"), Vector3(0, 0.27, 0.11), Vector3(-15, 0, 0), Vector3(1, 1, 0.7))


## A floppy storybook witch hat: wide brim, banded crown, bent tip, star buckle.
func _witch_hat(head: Node3D, col: Color, accent: Color, big: float) -> void:
	big *= 0.86
	var hat := Art.node(head, "Hat", Vector3(0, 0.27, -0.06))
	hat.rotation_degrees = Vector3(-18, 0, 6)
	_p(hat, Art.cyl(0.6 * big, 0.62 * big, 0.035), col)
	_p(hat, Art.torus(0.56 * big, 0.63 * big), col.darkened(0.08), Vector3(0, -0.005, 0), Vector3.ZERO, Vector3(1, 0.5, 1))
	_p(hat, Art.cyl(0.29 * big, 0.31 * big, 0.09), accent, Vector3(0, 0.055, 0))
	_p(hat, Art.cyl(0.15 * big, 0.3 * big, 0.36 * big), col, Vector3(0, 0.27 * big, 0))
	var tip := Art.node(hat, "Tip", Vector3(0, 0.44 * big, 0))
	tip.rotation_degrees.x = -38
	_p(tip, Art.cyl(0.02, 0.15 * big, 0.32 * big), col, Vector3(0, 0.14 * big, 0))
	_p(hat, Art.sphere(0.055), Color("ffe27a"), Vector3(0, 0.06, 0.3 * big), Vector3(0, 0, 45), Vector3(1, 1, 0.4), 1.8)


# =============================================================== animation
## Maps the action names the player uses onto this model's own moves.
func action(name: String, speed := 1.0, hold := false) -> void:
	var n := name.to_lower()
	var move := "slash"
	var base := 0.5
	if n.contains("death"):
		move = "faint"
		base = 0.8
	elif n.contains("hit"):
		move = "hit"
		base = 0.35
	elif n.contains("dodge"):
		move = "roll"
		base = 0.45
	elif n.contains("spellcast_long"):
		move = "cast_big"
		base = 0.9
	elif n.contains("spellcast_raise"):
		move = "cast"
		base = 0.6
	elif n.contains("spellcast") or n.contains("shoot"):
		move = "shoot"
		base = 0.32
	elif n.contains("dualwield"):
		move = "dual_stab" if n.contains("stab") else ("dual_chop" if n.contains("chop") else "dual")
		base = 0.42
	elif n.contains("chop"):
		move = "chop"
		base = 0.55
	elif n.contains("stab"):
		move = "stab"
		base = 0.4
	elif n.contains("horizontal"):
		move = "sweep"
		base = 0.45
	elif n.contains("cheer"):
		move = "cheer"
		base = 1.0
	_act = move
	_act_t = 0.0
	_act_dur = clampf(base * 2.0 / maxf(0.5, speed), 0.16, 1.4)
	_hold = hold
	_flip = -_flip


func clear_action() -> void:
	_act = ""
	_hold = false
	_body.rotation = Vector3.ZERO
	_body.position = Vector3(0, 0.55, 0)


func set_calm(_v: bool) -> void:
	pass


func _process(delta: float) -> void:
	if _body == null:
		return
	_t += delta * speed_scale
	_walk = move_toward(_walk, 1.0 if moving and _act == "" else 0.0, delta * 7.0)
	# Blink now and then.
	_blink_t -= delta
	var eye_y := 1.0
	if _blink_t < 0.12:
		eye_y = 0.15
		if _blink_t < 0.0:
			_blink_t = randf_range(2.0, 4.5)
	for e in _eye_nodes:
		e.scale.y = lerpf(e.scale.y, eye_y, minf(1.0, delta * 30.0))
	# Base pose: a bouncy little walk, or gentle breathing.
	var ph := _t * 10.0
	var w := _walk
	var pose := {
		"y": absf(sin(ph)) * 0.05 * w + sin(_t * 2.2) * 0.006 * (1.0 - w),
		"rx": 0.1 * w, "ry": 0.0, "rz": sin(ph) * 0.04 * w,
		"al": sin(ph) * 0.6 * w, "ar": -sin(ph) * 0.6 * w, "alz": 0.0, "arz": 0.0,
		"ll": -sin(ph) * 0.7 * w, "lr": sin(ph) * 0.7 * w,
		# The head tips up a little so the face reads from the high camera.
		"hx": -0.2, "hz": sin(_t * 1.3) * 0.03 * (1.0 - w), "sq": 1.0 + sin(_t * 2.2) * 0.012 * (1.0 - w),
	}
	if _act != "":
		_act_t += delta
		var k := clampf(_act_t / _act_dur, 0.0, 1.0)
		_apply_action(pose, k)
		if k >= 1.0 and not _hold:
			_act = ""
	var f := minf(1.0, delta * 22.0)
	_body.position.y = lerpf(_body.position.y, 0.55 + float(pose["y"]), f)
	if _act == "roll":
		_body.rotation.x = float(pose["rx"])
	else:
		_body.rotation.x = lerp_angle(_body.rotation.x, float(pose["rx"]), f)
	_body.rotation.y = lerp_angle(_body.rotation.y, float(pose["ry"]), f)
	_body.rotation.z = lerp_angle(_body.rotation.z, float(pose["rz"]), f)
	_body.scale = _body.scale.lerp(Vector3(1.0 / sqrt(float(pose["sq"])), float(pose["sq"]), 1.0 / sqrt(float(pose["sq"]))), f)
	if _shoulders.size() == 2:
		_shoulders[0].rotation.x = lerp_angle(_shoulders[0].rotation.x, float(pose["al"]), f)
		_shoulders[1].rotation.x = lerp_angle(_shoulders[1].rotation.x, float(pose["ar"]), f)
		_shoulders[0].rotation.z = lerp_angle(_shoulders[0].rotation.z, -0.22 + float(pose["alz"]), f)
		_shoulders[1].rotation.z = lerp_angle(_shoulders[1].rotation.z, 0.22 + float(pose["arz"]), f)
	if _hips.size() == 2:
		_hips[0].rotation.x = lerp_angle(_hips[0].rotation.x, float(pose["ll"]), f)
		_hips[1].rotation.x = lerp_angle(_hips[1].rotation.x, float(pose["lr"]), f)
	_headn.rotation.x = lerp_angle(_headn.rotation.x, float(pose["hx"]), f)
	_headn.rotation.z = lerp_angle(_headn.rotation.z, float(pose["hz"]), f)
	if _wing_l:
		var flap := sin(_t * (16.0 if moving else 7.0)) * 0.4
		_wing_l.rotation.y = flap
		_wing_r.rotation.y = -flap


## Eases a value through windup -> strike -> recover.
static func _swing(k: float, rest: float, up: float, down: float) -> float:
	if k < 0.28:
		return lerpf(rest, up, ease(k / 0.28, 0.5))
	if k < 0.55:
		return lerpf(up, down, ease((k - 0.28) / 0.27, 2.0))
	return lerpf(down, rest, (k - 0.55) / 0.45)


func _apply_action(p: Dictionary, k: float) -> void:
	var fl := _flip
	match _act:
		"slash":
			p["ar"] = _swing(k, 0.0, -2.7, 0.5)
			p["arz"] = _swing(k, 0.0, 0.3, -0.5)
			p["ry"] = _swing(k, 0.0, 0.35, -0.45)
			p["rx"] = _swing(k, 0.0, -0.08, 0.15)
		"sweep":
			p["ar"] = -1.45
			p["arz"] = _swing(k, 0.0, 0.9, -0.6)
			p["ry"] = _swing(k, 0.0, 0.9 * fl, -0.9 * fl)
		"chop":
			p["ar"] = _swing(k, 0.0, -3.0, 0.6)
			p["al"] = _swing(k, 0.0, -2.6, 0.4)
			p["sq"] = 1.0 - 0.12 * clampf(1.0 - absf(k - 0.55) / 0.15, 0.0, 1.0)
			p["rx"] = _swing(k, 0.0, -0.15, 0.25)
		"stab":
			p["ar"] = _swing(k, 0.0, -0.6, -1.65)
			p["rx"] = _swing(k, 0.0, -0.05, 0.22)
		"shoot":
			p["ar"] = _swing(k, 0.0, -1.9, -1.45)
			p["rx"] = _swing(k, 0.0, 0.05, -0.08)
		"cast":
			var u := clampf(k * 3.0, 0.0, 1.0) * clampf((1.0 - k) * 3.0, 0.0, 1.0)
			p["al"] = -2.8 * u
			p["ar"] = -2.8 * u
			p["alz"] = -0.25 * u
			p["arz"] = 0.25 * u
			p["rx"] = -0.12 * u
			p["hx"] = -0.2 - 0.25 * u
		"cast_big":
			var u := clampf(k * 3.0, 0.0, 1.0) * clampf((1.0 - k) * 3.0, 0.0, 1.0)
			p["al"] = -2.9 * u
			p["ar"] = -2.9 * u
			p["alz"] = -0.5 * u
			p["arz"] = 0.5 * u
			p["y"] = 0.18 * u
			p["hx"] = -0.2 - 0.3 * u
			p["ll"] = 0.3 * u
			p["lr"] = -0.2 * u
		"dual":
			p["ar"] = _swing(k, 0.0, -2.0, 0.3)
			p["al"] = _swing(k, 0.0, 0.3, -2.0)
			p["arz"] = _swing(k, 0.0, 0.6, -0.6) * fl
			p["alz"] = _swing(k, 0.0, -0.6, 0.6) * fl
			p["ry"] = _swing(k, 0.0, 0.4 * fl, -0.4 * fl)
		"dual_chop":
			p["ar"] = _swing(k, 0.0, -2.9, 0.5)
			p["al"] = _swing(k, 0.0, -2.9, 0.5)
			p["rx"] = _swing(k, 0.0, -0.12, 0.2)
		"dual_stab":
			p["ar"] = _swing(k, 0.0, -0.5, -1.7)
			p["al"] = _swing(k, 0.0, -0.5, -1.7)
			p["rx"] = _swing(k, 0.0, -0.05, 0.28)
		"roll":
			# A quick forward somersault.
			p["rx"] = ease(k, 0.6) * TAU
			p["y"] = sin(k * PI) * 0.2
			p["al"] = -1.2
			p["ar"] = -1.2
			p["ll"] = -1.3
			p["lr"] = -1.3
		"hit":
			var u := 1.0 - k
			p["rx"] = -0.35 * u
			p["hx"] = -0.3 * u
			p["sq"] = 1.0 - 0.15 * u
			p["al"] = -0.8 * u
			p["ar"] = -0.8 * u
		"faint":
			var u := ease(k, 0.4)
			p["rz"] = 1.45 * u
			p["y"] = -0.32 * u
			p["al"] = -0.6 * u
			p["hz"] = 0.3 * u
		"cheer":
			var wave := sin(k * TAU * 3.0)
			p["al"] = -2.9
			p["ar"] = -2.9
			p["alz"] = -0.3 + wave * 0.2
			p["arz"] = 0.3 - wave * 0.2
			p["y"] = absf(sin(k * TAU * 2.0)) * 0.12
