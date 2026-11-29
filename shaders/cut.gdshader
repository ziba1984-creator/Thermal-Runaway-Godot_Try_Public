// 断面（r-z 平面）の温度マップ。R=現在温度(0-1200°C 正規化), G=最高到達温度
shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D temp_tex : filter_linear, repeat_disable;
uniform float radius = 2.3;
uniform float height = 8.0;
uniform float core_ratio = 0.065;
uniform float t_range = 1200.0;

varying vec3 lp;

void vertex() {
	lp = VERTEX;
}

vec3 inferno(float t) {
	const vec3 c0 = vec3(0.0002189403691192265, 0.001651004631001012, -0.01948089843709184);
	const vec3 c1 = vec3(0.1065134194856116, 0.5639564367884091, 3.932712388889277);
	const vec3 c2 = vec3(11.60249308247187, -3.972853965665698, -15.9423941062914);
	const vec3 c3 = vec3(-41.70399613139459, 17.43639888205313, 44.35414519872813);
	const vec3 c4 = vec3(77.162935699427, -33.40235894210092, -81.80730925738993);
	const vec3 c5 = vec3(-71.31942824499214, 32.62606426397723, 73.20951985803202);
	const vec3 c6 = vec3(25.13112622477341, -12.24266895238567, -23.07032500287172);
	t = clamp(t, 0.0, 1.0);
	return c0 + t * (c1 + t * (c2 + t * (c3 + t * (c4 + t * (c5 + t * c6)))));
}

void fragment() {
	float r = abs(lp.x) / radius;
	if (r < core_ratio) {
		ALBEDO = vec3(0.02);
	} else if (r > 0.985) {
		ALBEDO = vec3(0.55, 0.56, 0.58);   // 缶の肉厚
	} else {
		float u = (r - core_ratio) / (1.0 - core_ratio);
		float v = clamp(lp.y / height + 0.5, 0.0, 1.0);
		float tn = texture(temp_tex, vec2(u, v)).r;
		vec3 col = inferno(tn * 0.95 + 0.05);
		// 巻回体の層（約1mmピッチ）をうっすら
		float layer = 0.93 + 0.07 * sin(r * radius * 10.0 * 6.2831);
		// 100°Cごとの等温線
		float tc = tn * t_range / 100.0;
		float w = fwidth(tc) * 1.2;
		float d = abs(fract(tc + 0.5) - 0.5);
		float iso = 1.0 - smoothstep(0.0, w, d);
		col = mix(col * layer, vec3(1.0), iso * 0.35);
		ALBEDO = col;
	}
}
