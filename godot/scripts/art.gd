class_name Art
extends RefCounted
## Shared shaders, materials, meshes and effect helpers.
## Everything visual in the game is built from these primitives.

const TOON_LIGHT := """
void light() {
	float ndl = dot(NORMAL, LIGHT);
	float band = smoothstep(0.0, 0.12, ndl) * 0.75 + smoothstep(0.45, 0.6, ndl) * 0.25;
	DIFFUSE_LIGHT += LIGHT_COLOR / PI * ATTENUATION * band;
}
"""

const TOON := """
shader_type spatial;
render_mode cull_back;
uniform vec4 albedo : source_color = vec4(1.0);
uniform vec4 emission_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emission_energy = 0.0;
uniform float rim = 0.3;
uniform vec4 rim_tint : source_color = vec4(1.0, 0.86, 0.96, 1.0);
void fragment() {
	ALBEDO = albedo.rgb * COLOR.rgb;
	float r = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	EMISSION = emission_color.rgb * COLOR.rgb * emission_energy + rim_tint.rgb * r * rim;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
"""

## Toon shading for textured KayKit models (CC0 by Kay Lousberg). Their
## atlas is a grid of gradient cells; up to three cells can be recolored
## (robe, hair, cape) so the character creator's colors still apply. A soft
## pastel lift keeps them in the game's dreamy palette.
const TOON_TEX := """
shader_type spatial;
render_mode cull_back;
uniform sampler2D tex : source_color, filter_linear_mipmap;
uniform vec4 tint : source_color = vec4(1.0);
uniform float lift = 0.12;
uniform float sat = 1.05;
uniform float rim = 0.35;
uniform vec4 rim_tint : source_color = vec4(1.0, 0.86, 0.96, 1.0);
uniform vec4 emission_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emission_energy = 0.0;
uniform vec4 recolor : source_color = vec4(1.0, 1.0, 1.0, 0.0);
uniform vec4 swap_a_rect = vec4(-1.0);
uniform vec4 swap_a : source_color = vec4(1.0);
uniform vec4 swap_b_rect = vec4(-1.0);
uniform vec4 swap_b : source_color = vec4(1.0);
uniform vec4 swap_c_rect = vec4(-1.0);
uniform vec4 swap_c : source_color = vec4(1.0);
bool inside(vec2 uv, vec4 r) {
	return uv.x >= r.x && uv.x <= r.z && uv.y >= r.y && uv.y <= r.w;
}
vec3 swap(vec3 col, vec2 uv, vec4 r, vec4 c) {
	if (!inside(uv, r)) {
		return col;
	}
	float v = clamp((uv.y - r.y) / max(r.w - r.y, 0.001), 0.0, 1.0);
	return c.rgb * mix(1.12, 0.62, v);
}
void fragment() {
	vec3 col = texture(tex, UV).rgb;
	col = swap(col, UV, swap_a_rect, swap_a);
	col = swap(col, UV, swap_b_rect, swap_b);
	col = swap(col, UV, swap_c_rect, swap_c);
	float l0 = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(col, recolor.rgb * (0.3 + l0 * 0.8), recolor.a);
	float l = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(vec3(l), col, sat);
	col = mix(col, vec3(1.0, 0.95, 1.0), lift);
	ALBEDO = col * tint.rgb * COLOR.rgb;
	float r = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	EMISSION = emission_color.rgb * emission_energy + rim_tint.rgb * r * rim;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
"""

## Additive sweep for wand slashes: UV.x runs along the arc, UV.y from the
## inner to the outer edge. A bright head travels along the arc and leaves
## a fading tail behind it.
const SLASH := """
shader_type spatial;
render_mode blend_mix, unshaded, cull_disabled, depth_draw_never, shadows_disabled;
uniform vec4 color : source_color = vec4(1.0, 0.6, 0.85, 1.0);
uniform float progress = 0.0;
uniform float fade = 1.0;
void fragment() {
	float a = UV.x;
	float r = UV.y;
	float tail = smoothstep(progress - 0.6, progress, a) * (1.0 - smoothstep(progress, progress + 0.04, a));
	float body = smoothstep(0.0, 0.3, r) * (1.0 - smoothstep(0.9, 1.0, r));
	float core = pow(r, 3.0);
	vec3 c = mix(color.rgb, vec3(1.0, 0.99, 0.96), smoothstep(0.35, 0.9, r));
	ALBEDO = c;
	ALPHA = clamp(tail * body * fade * (0.85 + core * 0.6), 0.0, 1.0);
}
"""

## Toon shading with a painted surface texture projected from world space
## (triplanar), for walls and roofs built from plain boxes.
const TOON_TRI := """
shader_type spatial;
render_mode cull_back;
uniform vec4 albedo : source_color = vec4(1.0);
uniform vec4 mortar : source_color = vec4(0.5, 0.45, 0.55, 1.0);
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform float detail_scale = 0.4;
uniform float rim = 0.25;
uniform vec4 rim_tint : source_color = vec4(1.0, 0.86, 0.96, 1.0);
varying vec3 wpos;
varying vec3 wnrm;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	vec3 bl = pow(abs(wnrm), vec3(4.0));
	bl /= (bl.x + bl.y + bl.z);
	vec4 d = texture(detail, wpos.zy * detail_scale) * bl.x
		+ texture(detail, wpos.xz * detail_scale) * bl.y
		+ texture(detail, wpos.xy * detail_scale) * bl.z;
	vec3 c = mix(mortar.rgb, albedo.rgb, d.a) * (d.r * 1.25);
	ALBEDO = c * COLOR.rgb;
	float r = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	EMISSION = rim_tint.rgb * r * rim;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
"""

## Inverted-hull line art drawn over characters and critters (material_overlay).
const OUTLINE := """
shader_type spatial;
render_mode unshaded, cull_front, depth_draw_opaque, shadows_disabled, fog_disabled;
uniform vec4 color : source_color = vec4(0.30, 0.20, 0.40, 1.0);
uniform float width = 0.02;
void vertex() {
	VERTEX += NORMAL * width;
}
void fragment() {
	ALBEDO = color.rgb;
}
"""

const TOON_ALPHA := """
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque;
uniform vec4 albedo : source_color = vec4(1.0);
uniform vec4 emission_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emission_energy = 0.0;
uniform float rim = 0.3;
uniform vec4 rim_tint : source_color = vec4(1.0, 0.86, 0.96, 1.0);
void fragment() {
	ALBEDO = albedo.rgb * COLOR.rgb;
	float r = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.0);
	EMISSION = emission_color.rgb * emission_energy + rim_tint.rgb * r * rim;
	ALPHA = albedo.a;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
"""

const GROUND := """
shader_type spatial;
uniform vec4 color_a : source_color = vec4(0.55, 0.82, 0.5, 1.0);
uniform vec4 color_b : source_color = vec4(0.42, 0.72, 0.45, 1.0);
uniform vec4 mortar : source_color = vec4(0.6, 0.55, 0.6, 1.0);
uniform int pattern = 0;
uniform float scale = 0.18;
uniform float tile = 1.3;
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform bool has_detail = false;
uniform float detail_scale = 0.3;
varying vec3 wpos;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec3 c;
	if (has_detail) {
		// Painted surface texture: RGB = shading, A = stone vs mortar.
		// Large, soft color drift hides the texture repeat.
		vec4 d = texture(detail, wpos.xz * detail_scale);
		float n = noise(wpos.xz * scale) * 0.65 + noise(wpos.xz * scale * 4.0) * 0.35;
		vec3 base = mix(color_a.rgb, color_b.rgb, n);
		c = mix(mortar.rgb, base, d.a) * (d.r * 1.25);
	} else if (pattern == 0) {
		float n = noise(wpos.xz * scale) * 0.65 + noise(wpos.xz * scale * 5.0) * 0.35;
		c = mix(color_a.rgb, color_b.rgb, n);
	} else if (pattern == 1) {
		vec2 g = wpos.xz * tile;
		g.x += mod(floor(g.y), 2.0) * 0.5;
		vec2 id = floor(g);
		vec2 f = fract(g);
		float e = smoothstep(0.0, 0.07, f.x) * smoothstep(0.0, 0.07, f.y) * smoothstep(1.0, 0.93, f.x) * smoothstep(1.0, 0.93, f.y);
		vec3 stone = mix(color_a.rgb, color_b.rgb, hash(id));
		c = mix(mortar.rgb, stone, e);
	} else {
		vec2 g = wpos.xz * tile;
		float plank = fract(g.x);
		float seam = smoothstep(0.0, 0.05, plank) * smoothstep(1.0, 0.95, plank);
		float grain = noise(vec2(floor(g.x) * 13.0, wpos.z * 0.8)) * 0.5 + noise(wpos.xz * vec2(2.0, 12.0)) * 0.2;
		c = mix(mortar.rgb, mix(color_a.rgb, color_b.rgb, grain), seam);
	}
	ALBEDO = c;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
"""

const WATER := """
shader_type spatial;
render_mode blend_mix, cull_back;
uniform vec4 deep : source_color = vec4(0.35, 0.55, 0.95, 1.0);
uniform vec4 shallow : source_color = vec4(0.55, 0.9, 1.0, 1.0);
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	float w = sin(wpos.x * 2.2 + TIME * 1.3) * sin(wpos.z * 2.6 - TIME * 1.1);
	ALBEDO = mix(deep.rgb, shallow.rgb, 0.5 + 0.5 * w);
	float glint = smoothstep(0.93, 0.99, sin(wpos.x * 6.0 + TIME * 2.0) * sin(wpos.z * 5.0 - TIME * 1.6));
	EMISSION = vec3(1.0) * glint * 0.6 + shallow.rgb * 0.12;
	ALPHA = 0.82;
	ROUGHNESS = 0.2;
}
"""

## Animal-Crossing-style water: clear turquoise that deepens away from the
## shore, a soft white foam ring at the edge, drifting caustic ripples and
## sparkles. shape 0 = round pond (center + radius), 1 = stream band along X.
const WATER2 := """
shader_type spatial;
render_mode blend_mix, cull_back, unshaded, depth_draw_opaque;
uniform vec4 shallow : source_color = vec4(0.55, 0.92, 0.88, 1.0);
uniform vec4 deep : source_color = vec4(0.16, 0.6, 0.78, 1.0);
uniform vec4 foam : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform int shape = 0;
uniform vec2 center = vec2(0.0);
uniform vec2 size = vec2(3.0, 3.0);
uniform float flow = 0.0;
varying vec3 wpos;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 p = wpos.xz;
	vec2 rel = p - center;
	float edge = shape == 0 ? size.x - length(rel) : size.y - abs(rel.y);
	vec2 drift = vec2(TIME * (0.25 + flow), TIME * 0.12);
	float wob = noise(p * 1.7 + drift) - 0.5;
	// Depth gradient, slightly wobbly so it feels alive.
	float depth = smoothstep(0.1, shape == 0 ? size.x * 0.75 : size.y * 0.9, edge + wob * 0.25);
	vec3 col = mix(shallow.rgb, deep.rgb, depth);
	// Caustic ripples: where two drifting noises meet, thin bright lines.
	float n1 = noise(p * 2.2 + drift * 1.3);
	float n2 = noise(p * 2.2 * 1.17 - drift.yx * 1.1 + 7.3);
	float caustic = smoothstep(0.07, 0.0, abs(n1 - n2));
	col += vec3(0.75, 1.0, 1.0) * caustic * (0.28 - depth * 0.12);
	// Foam: a soft white band at the shore plus a faint second ring.
	float f1 = 1.0 - smoothstep(0.0, 0.28 + wob * 0.18, edge);
	float f2 = smoothstep(0.5, 0.95, sin(edge * 7.0 - TIME * 1.8)) * (1.0 - smoothstep(0.3, 0.9, edge)) * 0.55;
	col = mix(col, foam.rgb, clamp(f1 + f2, 0.0, 1.0));
	// Sparkles.
	float g = noise(p * 9.0 + vec2(TIME * 0.7, -TIME * 0.5));
	col += vec3(1.0) * smoothstep(0.88, 0.97, g) * (1.0 - f1) * 0.7;
	ALBEDO = col;
	ALPHA = mix(0.72, 0.93, depth) + f1 * 0.07;
}
"""

## Fluffy stylized foliage: normals point out from the canopy center (baked
## into the mesh), shaded with a three-tone ramp and a painted leaf texture,
## swaying a little in the wind.
const FOLIAGE := """
shader_type spatial;
render_mode cull_back, unshaded;
uniform vec4 albedo : source_color = vec4(0.5, 0.82, 0.42, 1.0);
uniform vec4 shade_tint : source_color = vec4(0.35, 0.55, 0.75, 1.0);
uniform vec4 light_tint : source_color = vec4(1.0, 0.98, 0.7, 1.0);
uniform sampler2D leaves : filter_linear_mipmap, repeat_enable;
uniform float leaf_scale = 1.1;
uniform vec3 sun_dir = vec3(-0.45, 0.75, 0.45);
uniform float sway = 0.06;
varying vec3 lpos;
varying vec3 wnrm;
void vertex() {
	lpos = VERTEX;
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = max(VERTEX.y + 1.0, 0.0);
	VERTEX.x += sin(TIME * 1.3 + wp.x * 0.35 + wp.z * 0.2) * sway * h;
	VERTEX.z += cos(TIME * 1.1 + wp.z * 0.3) * sway * 0.6 * h;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	vec3 n = normalize(wnrm);
	float ndl = dot(n, normalize(sun_dir));
	// Three soft bands: shadow, body, sunny top.
	float body = smoothstep(-0.35, -0.05, ndl);
	float top = smoothstep(0.45, 0.75, ndl);
	vec3 base = albedo.rgb * COLOR.rgb;
	vec3 c = mix(base * shade_tint.rgb * 0.95, base, body);
	c = mix(c, base * light_tint.rgb * 1.18, top);
	vec3 bl = pow(abs(n), vec3(3.0));
	bl /= (bl.x + bl.y + bl.z);
	float lf = texture(leaves, lpos.zy * leaf_scale).r * bl.x + texture(leaves, lpos.xz * leaf_scale).r * bl.y
		+ texture(leaves, lpos.xy * leaf_scale).r * bl.z;
	c *= 0.78 + lf * 0.45;
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	ALBEDO = c + light_tint.rgb * rim * 0.12;
}
"""

const SKY := """
shader_type sky;
uniform vec3 top = vec3(0.12, 0.1, 0.32);
uniform vec3 mid = vec3(0.45, 0.3, 0.62);
uniform vec3 horizon = vec3(1.0, 0.66, 0.68);
uniform vec3 bottom = vec3(0.2, 0.15, 0.3);
uniform vec3 moon_dir = vec3(-0.35, 0.42, -0.84);
float hash(vec3 p) { return fract(sin(dot(p, vec3(12.9898, 78.233, 45.164))) * 43758.5453); }
void sky() {
	vec3 d = normalize(EYEDIR);
	float h = d.y;
	vec3 col = mix(horizon, mid, smoothstep(0.0, 0.25, h));
	col = mix(col, top, smoothstep(0.25, 0.75, h));
	col = mix(bottom, col, smoothstep(-0.25, 0.02, h));
	vec3 cell = floor(d * 160.0);
	float s = hash(cell);
	float tw = 0.6 + 0.4 * sin(TIME * (1.0 + s * 3.0) + s * 40.0);
	col += vec3(1.0, 0.95, 1.0) * step(0.9955, s) * smoothstep(0.08, 0.5, h) * tw;
	vec3 md = normalize(moon_dir);
	float m = dot(d, md);
	col += vec3(1.0, 0.95, 0.85) * smoothstep(0.9982, 0.9987, m);
	col += vec3(0.9, 0.8, 1.0) * pow(max(m, 0.0), 180.0) * 0.5;
	col += vec3(1.0, 0.7, 0.8) * pow(max(m, 0.0), 12.0) * 0.08;
	COLOR = col;
}
"""

static var _shaders := {}
static var _mats := {}
static var _meshes := {}
static var _textures := {}
static var font: Font


static func shader(code_name: String) -> Shader:
	if not _shaders.has(code_name):
		var s := Shader.new()
		match code_name:
			"toon": s.code = TOON + TOON_LIGHT
			"toon_alpha": s.code = TOON_ALPHA + TOON_LIGHT
			"toon_tex": s.code = TOON_TEX + TOON_LIGHT
			"slash": s.code = SLASH
			"outline": s.code = OUTLINE
			"water2": s.code = WATER2
			"foliage": s.code = FOLIAGE
			"toon_tri": s.code = TOON_TRI + TOON_LIGHT
			"ground": s.code = GROUND + TOON_LIGHT
			"water": s.code = WATER
			"sky": s.code = SKY
		_shaders[code_name] = s
	return _shaders[code_name]


## A crescent ribbon in the XZ plane facing +Z, spanning `span` radians.
static func slash_mesh(inner: float, outer: float, span: float) -> ArrayMesh:
	var key := "slash|%.2f|%.2f|%.2f" % [inner, outer, span]
	if _meshes.has(key):
		return _meshes[key]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 24
	var pts: Array = []
	for i in n + 1:
		var t := float(i) / n
		var ang := -span / 2.0 + span * t
		# The ribbon is thickest in the middle and tapers to points at both ends.
		var w := (outer - inner) * (0.25 + 0.75 * sin(PI * t))
		var ri := outer - w
		var d := Vector3(sin(ang), 0, cos(ang))
		pts.append([d * ri, d * outer, t])
	for i in n:
		var a: Array = pts[i]
		var b: Array = pts[i + 1]
		for v in [[a[0], a[2], 0.0], [b[0], b[2], 0.0], [b[1], b[2], 1.0], [a[0], a[2], 0.0], [b[1], b[2], 1.0], [a[1], a[2], 1.0]]:
			st.set_uv(Vector2(v[1], v[2]))
			st.set_normal(Vector3.UP)
			st.add_vertex(v[0])
	var m := st.commit()
	_meshes[key] = m
	return m


static func foliage_mat(c: Color, sway := 0.06) -> ShaderMaterial:
	var key := "foliage|%s|%.2f" % [c.to_html(false), sway]
	if _mats.has(key):
		return _mats[key]
	var m := ShaderMaterial.new()
	m.shader = shader("foliage")
	m.set_shader_parameter("albedo", c)
	m.set_shader_parameter("leaves", surface("leaves"))
	m.set_shader_parameter("sway", sway)
	# Pink and warm canopies get a creamy highlight instead of a yellow one.
	if c.r > c.g:
		m.set_shader_parameter("light_tint", Color(1.0, 0.95, 0.95))
		m.set_shader_parameter("shade_tint", Color(0.72, 0.6, 0.85))
	_mats[key] = m
	return m


## A round, cloud-like canopy: a big core plus leaf clumps, merged into one
## mesh whose normals mostly point away from the canopy center.
static func canopy_mesh(variant: int, clumps := 7) -> ArrayMesh:
	var key := "canopy|%d|%d" % [variant, clumps]
	if _meshes.has(key):
		return _meshes[key]
	var rng := RandomNumberGenerator.new()
	rng.seed = 1000 + variant
	var balls: Array = [[Vector3(0, 0, 0), 1.0]]
	for i in clumps:
		var a := TAU * i / clumps + rng.randf_range(-0.3, 0.3)
		var up := rng.randf_range(-0.15, 0.75)
		var dir := Vector3(cos(a), up, sin(a)).normalized()
		balls.append([dir * rng.randf_range(0.6, 0.75), rng.randf_range(0.5, 0.68)])
	balls.append([Vector3(rng.randf_range(-0.15, 0.15), 0.72, rng.randf_range(-0.15, 0.15)), 0.62])
	var m := _merge_blobs(balls, Vector3(0, 0.1, 0), 0.7)
	_meshes[key] = m
	return m


## A tiered cedar: three soft stacked cones.
static func cedar_mesh() -> ArrayMesh:
	if _meshes.has("cedar"):
		return _meshes["cedar"]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var base := 0
	var tiers := [[0.0, 1.25, 1.2], [0.85, 0.95, 1.05], [1.6, 0.62, 0.95]]
	for t in tiers:
		var cm := CylinderMesh.new()
		cm.top_radius = 0.06
		cm.bottom_radius = t[1]
		cm.height = t[2]
		cm.radial_segments = 20
		cm.rings = 3
		var arr := cm.get_mesh_arrays()
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		for i in verts.size():
			var v: Vector3 = verts[i] + Vector3(0, float(t[0]) + float(t[2]) * 0.5, 0)
			var out := Vector3(v.x, 0.35, v.z).normalized()
			st.set_normal((norms[i] * 0.4 + out * 0.6).normalized())
			st.add_vertex(v)
		for i in idx:
			st.add_index(base + i)
		base += verts.size()
	var m := st.commit()
	_meshes["cedar"] = m
	return m


static func _merge_blobs(balls: Array, center: Vector3, blob: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var base := 0
	var sm := SphereMesh.new()
	sm.radial_segments = 18
	sm.rings = 10
	sm.radius = 1.0
	sm.height = 2.0
	var arr := sm.get_mesh_arrays()
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	for b in balls:
		var c: Vector3 = b[0]
		var r: float = b[1]
		for v in verts:
			var p := c + v * r
			var n := (v.normalized() * (1.0 - blob) + (p - center).normalized() * blob).normalized()
			st.set_normal(n)
			st.add_vertex(p)
		for i in idx:
			st.add_index(base + i)
		base += verts.size()
	return st.commit()


## A toon material with a painted surface (plaster, brick, shingles...).
static func mat_surf(c: Color, surf: String, repeat := 2.5) -> ShaderMaterial:
	var key := "surf|%s|%s|%.2f" % [c.to_html(false), surf, repeat]
	if _mats.has(key):
		return _mats[key]
	var m := ShaderMaterial.new()
	m.shader = shader("toon_tri")
	m.set_shader_parameter("albedo", c)
	m.set_shader_parameter("mortar", c.darkened(0.35).lerp(Color("6a5080"), 0.3))
	m.set_shader_parameter("detail", surface(surf))
	m.set_shader_parameter("detail_scale", 1.0 / repeat)
	_mats[key] = m
	return m


## Adds soft line art to every opaque mesh under `root`.
static func outline(root: Node, width := 0.02, col := Color(0.30, 0.20, 0.40)) -> void:
	var key := "outline|%.3f|%s" % [width, col.to_html()]
	if not _mats.has(key):
		var m := ShaderMaterial.new()
		m.shader = shader("outline")
		m.set_shader_parameter("width", width)
		m.set_shader_parameter("color", col)
		_mats[key] = m
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		# Tiny details (eyes, brows, buttons) stay crisp without a rim.
		if mi.mesh and mi.mesh.get_aabb().size.length() * mi.global_transform.basis.get_scale().x < 0.14:
			continue
		var mat := mi.material_override
		# Skip see-through parts (wings, glows) so they stay soft.
		if mat is ShaderMaterial and (mat as ShaderMaterial).shader == shader("toon_alpha"):
			continue
		mi.material_overlay = _mats[key]


static func get_font() -> Font:
	if font == null:
		var base: FontFile = load("res://fonts/Fredoka.ttf")
		var fv := FontVariation.new()
		fv.base_font = base
		fv.variation_opentype = {"wght": 600}
		font = fv
	return font


static func tex(name: String) -> Texture2D:
	if not _textures.has(name):
		_textures[name] = load("res://textures/%s.png" % name)
	return _textures[name]


## Toon material, cached per color/emission/alpha combination.
static func mat(c: Color, emit := 0.0, rim := 0.3) -> ShaderMaterial:
	var alpha := c.a < 0.99
	var key := "%s|%.2f|%.2f" % [c.to_html(true), emit, rim]
	if _mats.has(key):
		return _mats[key]
	var m := ShaderMaterial.new()
	m.shader = shader("toon_alpha" if alpha else "toon")
	m.set_shader_parameter("albedo", c)
	m.set_shader_parameter("rim", rim)
	if emit > 0.0:
		m.set_shader_parameter("emission_color", Color(c.r, c.g, c.b))
		m.set_shader_parameter("emission_energy", emit)
	_mats[key] = m
	return m


## Tileable painted surfaces (tools/make_surfaces.py), with mipmaps for the web.
static func surface(name: String) -> Texture2D:
	var key := "surf_" + name
	if not _textures.has(key):
		var src: Texture2D = load("res://textures/surf_%s.png" % name)
		var img := src.get_image()
		if img.is_compressed():
			img.decompress()
		img.generate_mipmaps()
		_textures[key] = ImageTexture.create_from_image(img)
	return _textures[key]


## `surf` picks a painted texture (cobble, asphalt, grass, planks, tiles...);
## `repeat` is how many metres one copy of it covers.
static func ground_mat(a: Color, b: Color, pattern := 0, tile := 1.3, mortar := Color(0.55, 0.5, 0.58), surf := "", repeat := 3.0) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader("ground")
	m.set_shader_parameter("color_a", a)
	m.set_shader_parameter("color_b", b)
	m.set_shader_parameter("pattern", pattern)
	m.set_shader_parameter("tile", tile)
	m.set_shader_parameter("mortar", mortar)
	if surf != "":
		m.set_shader_parameter("detail", surface(surf))
		m.set_shader_parameter("has_detail", true)
		m.set_shader_parameter("detail_scale", 1.0 / repeat)
	return m


# ---------------------------------------------------------------- meshes
static func sphere(r: float, hemi := false) -> Mesh:
	var key := "s%.3f%s" % [r, hemi]
	if not _meshes.has(key):
		var m := SphereMesh.new()
		m.radius = r
		m.height = r * (1.0 if hemi else 2.0)
		m.is_hemisphere = hemi
		m.radial_segments = 32 if r > 0.4 else (24 if r > 0.15 else 12)
		m.rings = 16 if r > 0.4 else (12 if r > 0.15 else 6)
		_meshes[key] = m
	return _meshes[key]


static func box(size: Vector3) -> Mesh:
	var key := "b%s" % size
	if not _meshes.has(key):
		var m := BoxMesh.new()
		m.size = size
		_meshes[key] = m
	return _meshes[key]


static func cyl(top: float, bottom: float, h: float, segs := 24) -> Mesh:
	var key := "c%.3f_%.3f_%.3f_%d" % [top, bottom, h, segs]
	if not _meshes.has(key):
		var m := CylinderMesh.new()
		m.top_radius = top
		m.bottom_radius = bottom
		m.height = h
		m.radial_segments = segs
		m.rings = 1
		_meshes[key] = m
	return _meshes[key]


static func capsule(r: float, h: float) -> Mesh:
	var key := "k%.3f_%.3f" % [r, h]
	if not _meshes.has(key):
		var m := CapsuleMesh.new()
		m.radius = r
		m.height = h
		m.radial_segments = 20
		m.rings = 8
		_meshes[key] = m
	return _meshes[key]


static func torus(inner: float, outer: float) -> Mesh:
	var key := "t%.3f_%.3f" % [inner, outer]
	if not _meshes.has(key):
		var m := TorusMesh.new()
		m.inner_radius = inner
		m.outer_radius = outer
		m.rings = 20
		m.ring_segments = 10
		_meshes[key] = m
	return _meshes[key]


static func prism(size: Vector3) -> Mesh:
	var key := "p%s" % size
	if not _meshes.has(key):
		var m := PrismMesh.new()
		m.size = size
		_meshes[key] = m
	return _meshes[key]


## Adds a colored mesh part to a parent node.
static func part(parent: Node3D, mesh: Mesh, color: Color, pos := Vector3.ZERO, rot := Vector3.ZERO,
		scl := Vector3.ONE, emit := 0.0, shadow := true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat(color, emit)
	mi.position = pos
	mi.rotation_degrees = rot
	mi.scale = scl
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


static func node(parent: Node3D, name: String, pos := Vector3.ZERO) -> Node3D:
	var n := Node3D.new()
	n.name = name
	n.position = pos
	parent.add_child(n)
	return n


## Static collision box.
static func collider(parent: Node3D, size: Vector3, pos: Vector3, rot_y := 0.0) -> StaticBody3D:
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	body.add_child(cs)
	body.position = pos
	body.rotation_degrees.y = rot_y
	parent.add_child(body)
	return body


static func collider_round(parent: Node3D, radius: float, height: float, pos: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = radius
	shape.height = height
	cs.shape = shape
	cs.position.y = height / 2
	body.add_child(cs)
	body.position = pos
	parent.add_child(body)
	return body


# --------------------------------------------------------------- effects
static func particle_mat(tex_name: String) -> StandardMaterial3D:
	var key := "pm_" + tex_name
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = tex(tex_name)
	m.no_depth_test = false
	_mats[key] = m
	return m


static func _fade_ramp(c: Color) -> Gradient:
	var g := Gradient.new()
	g.set_color(0, Color(c.r, c.g, c.b, 1.0))
	g.set_color(1, Color(c.r, c.g, c.b, 0.0))
	return g


## One-shot particle burst that frees itself.
static func burst(parent: Node, pos: Vector3, color: Color, amount := 24, tex_name := "sparkle",
		speed := 3.0, lifetime := 0.9, size := 0.3, gravity := Vector3(0, -3, 0), spread := 180.0) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	q.material = particle_mat(tex_name)
	p.mesh = q
	p.one_shot = true
	p.explosiveness = 0.9
	p.amount = amount
	p.lifetime = lifetime
	p.direction = Vector3.UP
	p.spread = spread
	p.initial_velocity_min = speed * 0.5
	p.initial_velocity_max = speed
	p.gravity = gravity
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.3
	p.color_ramp = _fade_ramp(color)
	p.position = pos
	parent.add_child(p)
	p.emitting = true
	parent.get_tree().create_timer(lifetime + 0.4).timeout.connect(p.queue_free)
	return p


## Continuous ambient particles (fireflies, sparkles, snow...).
static func ambient(parent: Node3D, pos: Vector3, extents: Vector3, color: Color, amount := 30,
		tex_name := "soft", size := 0.25, lifetime := 4.0, velocity := Vector3(0, 0.3, 0)) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	q.material = particle_mat(tex_name)
	p.mesh = q
	p.amount = amount
	p.lifetime = lifetime
	p.preprocess = lifetime
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = extents
	p.direction = velocity.normalized() if velocity.length() > 0 else Vector3.UP
	p.spread = 40.0
	p.initial_velocity_min = velocity.length() * 0.5
	p.initial_velocity_max = velocity.length()
	p.gravity = Vector3.ZERO
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.2, 0.8, 1.0])
	g.colors = PackedColorArray([Color(color, 0), color, color, Color(color, 0)])
	p.color_ramp = g
	p.position = pos
	parent.add_child(p)
	return p


## Floating text in 3D (damage numbers, "Perfect!", etc).
static func float_text(parent: Node, pos: Vector3, text: String, color: Color, size := 72, rise := 1.2, dur := 1.1) -> void:
	var l := Label3D.new()
	l.text = text
	l.font = get_font()
	l.font_size = size
	l.outline_size = 16
	l.outline_modulate = Color(0.22, 0.12, 0.3)
	l.modulate = color
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.render_priority = 10
	l.outline_render_priority = 9
	l.pixel_size = 0.006
	l.position = pos
	parent.add_child(l)
	l.scale = Vector3.ONE * 0.4
	var tw := l.create_tween()
	tw.set_parallel(true)
	tw.tween_property(l, "scale", Vector3.ONE, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(l, "position:y", pos.y + rise, dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(l, "modulate:a", 0.0, dur * 0.35).set_delay(dur * 0.65)
	tw.chain().tween_callback(l.queue_free)


static func light(parent: Node3D, pos: Vector3, color: Color, energy := 1.5, rng := 5.0) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.position = pos
	l.light_color = color
	l.light_energy = energy
	l.omni_range = rng
	l.omni_attenuation = 1.2
	l.shadow_enabled = false
	parent.add_child(l)
	return l


static func label3d(parent: Node3D, text: String, pos: Vector3, size := 48, color := Color.WHITE) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font = get_font()
	l.font_size = size
	l.outline_size = 12
	l.outline_modulate = Color(0.3, 0.15, 0.35)
	l.modulate = color
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.pixel_size = 0.008
	l.position = pos
	parent.add_child(l)
	return l
