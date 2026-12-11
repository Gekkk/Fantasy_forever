extends Node3D
## Dev tool: poses a hero through each move and saves mid-motion frames.

const MOVES := ["1H_Melee_Attack_Slice_Diagonal", "1H_Melee_Attack_Slice_Horizontal", "1H_Melee_Attack_Chop",
	"Spellcast_Shoot", "Spellcast_Raise", "Dodge_Forward", "Dualwield_Melee_Attack_Slice", "Hit_A", "Death_A"]


func _ready() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("cfe8c8")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("c7b3f0")
	env.ambient_light_energy = 0.4
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, -35, 0)
	sun.light_color = Color("ffe9d6")
	sun.light_energy = 0.85
	add_child(sun)
	var cam := Camera3D.new()
	cam.fov = 30
	cam.position = Vector3(1.6, 2.0, 4.2)
	add_child(cam)
	cam.look_at(Vector3(0, 0.75, 0))
	var style := OS.get_environment("LOOK_STYLE") if OS.get_environment("LOOK_STYLE") != "" else "witch"
	var hero: ModelAnim = Models.hero(style, Game.ROBE_COLORS[1], Game.HAIR_COLORS[1], true)
	add_child(hero)
	hero.rotation_degrees.y = 25
	for f in 10:
		await get_tree().process_frame
	var i := 0
	for mv in MOVES:
		hero.action(mv, 2.2, mv == "Death_A")
		for frac in [0.25, 0.45]:
			await get_tree().create_timer(0.5 * frac).timeout
			get_viewport().get_texture().get_image().save_png("user://anim_%02d.png" % i)
			i += 1
		await get_tree().create_timer(0.6).timeout
		hero.clear_action()
	# Walking pose too.
	hero.moving = true
	await get_tree().create_timer(0.37).timeout
	get_viewport().get_texture().get_image().save_png("user://anim_%02d.png" % i)
	get_tree().quit()
