// パック内セルの外装。テクスチャ列 = セル番号、行 = 高さ方向（下が負極側）
// R=外周温度, G=最高到達温度（0-1200°C 正規化）
shader_type spatial;

uniform sampler2D temp_tex : filter_linear, repeat_disable;
uniform float height = 8.0;
uniform float t_range = 1200.0;
uniform bool thermal = false;
instance uniform float cell_u = 0.5;
instance uniform float highlight = 0.0;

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

vec3 blackbody(float tc) {
	float x = clamp((tc - 500.0) / 900.0, 0.0, 1.0);
	vec3 a = mix(vec3(0.6, 0.02, 0.0), vec3(1.0, 0.25, 0.02), smoothstep(0.0, 0.35, x));
	return mix(a, vec3(1.0, 0.75, 0.4), smoothstep(0.35, 1.0, x));
}

void fragment() {
	float v = clamp(lp.y / height + 0.5, 0.0, 1.0);
	vec2 tv = texture(temp_tex, vec2(cell_u, v)).rg;
	float tc = tv.r * t_range;
	float tmax = tv.g * t_range;

	if (thermal) {
		vec3 col = inferno(tc / t_range * 0.95 + 0.05);
		float tcs = tc / 50.0;
		float iso = 1.0 - smoothstep(0.0, fwidth(tcs) * 1.2, abs(fract(tcs + 0.5) - 0.5));
		ALBEDO = mix(col, vec3(1.0), iso * 0.25);
		ROUGHNESS = 0.9;
		EMISSION = col * 0.6;
	} else {
		vec3 col = vec3(0.66, 0.67, 0.7);
		col = mix(col, vec3(0.78, 0.64, 0.36), smoothstep(200.0, 260.0, tmax));
		col = mix(col, vec3(0.50, 0.28, 0.32), smoothstep(260.0, 300.0, tmax));
		col = mix(col, vec3(0.22, 0.30, 0.58), smoothstep(290.0, 330.0, tmax));
		col = mix(col, vec3(0.32, 0.32, 0.34), smoothstep(360.0, 480.0, tmax));
		col = mix(col, vec3(0.08, 0.07, 0.07), smoothstep(550.0, 800.0, tmax));
		ALBEDO = col;
		METALLIC = 0.85 * (1.0 - smoothstep(350.0, 650.0, tmax));
		ROUGHNESS = 0.3 + 0.55 * smoothstep(250.0, 700.0, tmax);
		float glow = smoothstep(480.0, 1100.0, tc);
		EMISSION = blackbody(tc) * glow * glow * 6.0;
	}
	EMISSION += vec3(0.25, 0.7, 1.0) * highlight * 0.6;
}
