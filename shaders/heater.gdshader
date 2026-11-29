// バンドヒーター（コイル状の模様、通電時に発光）
shader_type spatial;
render_mode cull_disabled;

uniform bool cutaway = true;
uniform float glow = 0.0;

varying vec3 lp;

void vertex() {
	lp = VERTEX;
}

void fragment() {
	if (cutaway && lp.z > 0.0) {
		discard;
	}
	float coil = smoothstep(0.3, 0.5, abs(fract(lp.y * 2.5) - 0.5) * 2.0);
	if (FRONT_FACING) {
		ALBEDO = mix(vec3(0.25, 0.16, 0.1), vec3(0.6, 0.38, 0.18), coil);
		METALLIC = 0.6;
		ROUGHNESS = 0.5;
		EMISSION = vec3(1.0, 0.28, 0.04) * glow * coil * 3.0;
	} else {
		ALBEDO = vec3(0.04);
	}
}
