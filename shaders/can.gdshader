// 缶の外装。外周の温度で赤熱（黒体放射色）、最高到達温度で焼け色（テンパーカラー）
shader_type spatial;
render_mode cull_disabled;

uniform sampler2D temp_tex : filter_linear, repeat_disable;
uniform float height = 8.0;
uniform float t_range = 1200.0;
uniform bool cutaway = true;

varying vec3 lp;

void vertex() {
	lp = VERTEX;
}

vec3 blackbody(float tc) {
	float x = clamp((tc - 500.0) / 900.0, 0.0, 1.0);
	vec3 a = mix(vec3(0.6, 0.02, 0.0), vec3(1.0, 0.25, 0.02), smoothstep(0.0, 0.35, x));
	return mix(a, vec3(1.0, 0.75, 0.4), smoothstep(0.35, 1.0, x));
}

void fragment() {
	if (cutaway && lp.z > 0.0) {
		discard;
	}
	float v = clamp(lp.y / height + 0.5, 0.0, 1.0);
	vec2 tv = texture(temp_tex, vec2(1.0, v)).rg;
	float tc = tv.r * t_range;
	float tmax = tv.g * t_range;

	vec3 col = vec3(0.66, 0.67, 0.7);   // ニッケルめっき鋼
	col = mix(col, vec3(0.78, 0.64, 0.36), smoothstep(200.0, 260.0, tmax));  // 麦わら色
	col = mix(col, vec3(0.50, 0.28, 0.32), smoothstep(260.0, 300.0, tmax));  // 紫
	col = mix(col, vec3(0.22, 0.30, 0.58), smoothstep(290.0, 330.0, tmax));  // 青
	col = mix(col, vec3(0.32, 0.32, 0.34), smoothstep(360.0, 480.0, tmax));  // 灰
	col = mix(col, vec3(0.08, 0.07, 0.07), smoothstep(550.0, 800.0, tmax));  // 黒い酸化皮膜

	if (FRONT_FACING) {
		ALBEDO = col;
		METALLIC = 0.85 * (1.0 - smoothstep(350.0, 650.0, tmax));
		ROUGHNESS = 0.3 + 0.55 * smoothstep(250.0, 700.0, tmax);
	} else {
		ALBEDO = vec3(0.05);
		ROUGHNESS = 1.0;
	}
	float glow = smoothstep(480.0, 1100.0, tc);
	EMISSION = blackbody(tc) * glow * glow * 6.0;
}
