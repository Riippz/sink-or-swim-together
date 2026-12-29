shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_back, diffuse_burley, specular_schlick_ggx;

uniform float water_level : hint_range(0.0, 1.0) = 0.0;
uniform float pump_drain_factor : hint_range(0.0, 1.0) = 0.0;
uniform vec3 shallow_color : source_color = vec3(0.06, 0.68, 0.82);
uniform vec3 deep_color : source_color = vec3(0.01, 0.14, 0.26);
uniform vec3 foam_color : source_color = vec3(0.93, 0.98, 1.0);
uniform vec2 hull_half_extents = vec2(6.6, 2.6);
uniform vec4 player_positions[4];
uniform vec4 player_velocities[4];
uniform vec4 leak_positions[4];

uniform sampler2D normal_map_a : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D normal_map_b : hint_normal, repeat_enable, filter_linear_mipmap;
uniform sampler2D foam_noise_tex : repeat_enable, filter_linear_mipmap;

uniform sampler2D depth_texture : hint_depth_texture, filter_linear_mipmap;
uniform sampler2D screen_texture : hint_screen_texture, filter_linear_mipmap;

varying vec3 v_world_pos;
varying float v_wave_height;
varying float v_wake_foam;
varying float v_leak_foam;

float base_slosh_waves(vec2 xz, float t) {
	float amp = clamp(water_level * 2.2, 0.25, 1.0);
	float w1 = sin(xz.x * 1.45 + t * 2.3 + xz.y * 0.6) * 0.022;
	float w2 = cos(xz.y * 2.3 - t * 1.9 + xz.x * 0.85) * 0.016;
	float w3 = sin((xz.x - xz.y) * 3.5 + t * 3.1) * 0.009;
	return (w1 + w2 + w3) * amp;
}

float player_kelvin_wake(vec2 xz, float t, out float wake_foam) {
	float total = 0.0;
	wake_foam = 0.0;

	for (int i = 0; i < 4; i++) {
		if (player_positions[i].w <= 0.01) {
			continue;
		}
		vec2 rel = xz - player_positions[i].xz;
		float dist = length(rel);
		if (dist > 2.9) {
			continue;
		}

		vec2 vel = player_velocities[i].xy;
		float speed = length(vel);
		float turn_impulse = player_velocities[i].z;
		float step_pulse = player_velocities[i].w;

		if (speed > 0.2) {
			// Crisp directional Kelvin V-shaped bow wake parting water left and right.
			vec2 fwd = vel / speed;
			vec2 right = vec2(-fwd.y, fwd.x);
			float speed_norm = clamp(speed / 5.2, 0.25, 1.1);

			float along = dot(rel, fwd);
			float across = abs(dot(rel, right));
			float behind = 0.28 - along;

			if (behind > -0.20 && behind < 2.6) {
				float b_pos = max(0.0, behind);
				float arm_offset = 0.12 + b_pos * 0.37;
				float arm_dist = abs(across - arm_offset);
				float decay = exp(-b_pos * 0.92) * smoothstep(-0.18, 0.06, behind);

				float ridge = exp(-arm_dist * arm_dist * 24.0) * 0.036 * decay * speed_norm;
				float wavelets = sin(arm_dist * 21.0 - t * 11.5 + b_pos * 4.0) * exp(-arm_dist * 4.0) * 0.013 * decay * speed_norm;
				float trough = -exp(-across * across * 9.0) * exp(-b_pos * 1.15) * 0.018 * decay * speed_norm;
				float bow_push = exp(-dot(rel - fwd * 0.24, rel - fwd * 0.24) * 12.0) * 0.026 * speed_norm;

				total += ridge + wavelets + trough + bow_push;

				float v_foam = exp(-arm_dist * arm_dist * 38.0) * decay * speed_norm * 0.52;
				float bow_foam = exp(-dot(rel - fwd * 0.22, rel - fwd * 0.22) * 16.0) * speed_norm * 0.40;
				wake_foam += v_foam + bow_foam;
			}

			// Rhythmic footstep / wading splash ring (strongest in shallow-to-medium water).
			if (step_pulse > 0.02 && dist < 1.15) {
				float shallow_boost = mix(1.3, 0.78, clamp(water_level, 0.0, 1.0));
				float step_ring = sin(dist * 19.0 - (1.0 - step_pulse) * 9.5);
				float s_atten = exp(-dist * 3.0) * step_pulse * shallow_boost;
				total += step_ring * 0.020 * s_atten;
				wake_foam += smoothstep(0.55, 0.96, step_ring) * s_atten * 0.42;
			}

			if (turn_impulse > 0.12 && dist < 1.25) {
				float ring = sin(dist * 16.0 - t * 11.0);
				float t_atten = exp(-dist * 2.8) * turn_impulse;
				total += ring * 0.014 * t_atten;
				wake_foam += smoothstep(0.58, 0.96, ring) * t_atten * 0.30;
			}
		} else if (dist < 0.95) {
			// Very subtle localized idle ripple when standing still.
			float idle_ring = sin(dist * 16.0 - t * 4.5);
			float atten = exp(-dist * 3.6);
			total += idle_ring * 0.004 * atten;
			wake_foam += smoothstep(0.84, 0.99, idle_ring) * atten * 0.06;
		}
	}
	return total;
}

float leak_inflow_height(vec2 xz, float t, out float leak_foam) {
	float total = 0.0;
	leak_foam = 0.0;

	for (int i = 0; i < 4; i++) {
		float active = leak_positions[i].w;
		if (active <= 0.01) {
			continue;
		}
		float dist = length(xz - leak_positions[i].xz);
		if (dist < 2.8) {
			float churn = 0.042 + 0.014 * sin(t * 15.0 - dist * 20.0);
			float mound = exp(-dist * dist * 4.5) * churn * active;

			// Compact outward-spreading concentric ripple rings around the leak.
			float spread_atten = exp(-dist * 1.25) * active;
			float wave_phase = sin(dist * 13.0 - t * 11.0);
			float wave_front = wave_phase * 0.016 * spread_atten;
			total += mound + wave_front;

			float ring_crest = pow(smoothstep(0.58, 0.97, wave_phase), 2.0) * spread_atten * 0.35;
			float collar = exp(-abs(dist - 0.24) * 11.0) * 0.55 * active;
			leak_foam += ring_crest + collar;
		}
	}
	return total;
}

float macro_height(vec2 xz, float t, out float wf, out float lf) {
	wf = 0.0;
	lf = 0.0;
	return base_slosh_waves(xz, t) + player_kelvin_wake(xz, t, wf) + leak_inflow_height(xz, t, lf);
}

void vertex() {
	vec3 world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float wf = 0.0;
	float lf = 0.0;
	float h = macro_height(world_pos.xz, TIME, wf, lf);
	VERTEX.y += h;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wave_height = h;
	v_wake_foam = wf;
	v_leak_foam = lf;
}

void fragment() {
	float t = TIME;
	vec2 xz = v_world_pos.xz;

	// 1. Macro wave gradient (slosh + Kelvin V-wake + leak mounds).
	float eps_macro = 0.055;
	float d1 = 0.0;
	float d2 = 0.0;
	float h_c = macro_height(xz, t, d1, d2);
	float h_x = macro_height(xz + vec2(eps_macro, 0.0), t, d1, d2);
	float h_z = macro_height(xz + vec2(0.0, eps_macro), t, d1, d2);
	vec2 macro_grad = vec2((h_c - h_x) / eps_macro, (h_c - h_z) / eps_macro);

	// 2. Dual scrolling seamless NoiseTexture2D normal maps (broad swell + fine glittering micro-ripples).
	vec2 uv_a = xz * 0.22 + vec2(t * 0.048, t * 0.031);
	vec2 uv_b = xz * 0.52 + vec2(-t * 0.072, t * 0.058);
	vec3 na = texture(normal_map_a, uv_a).xyz * 2.0 - 1.0;
	vec3 nb = texture(normal_map_b, uv_b).xyz * 2.0 - 1.0;
	// Reoriented / whiteout normal blend for crisp micro-facets.
	vec2 micro_slope = (na.xy * 0.55 + nb.xy * 0.45);

	vec3 local_n = normalize(vec3(macro_grad.x + micro_slope.x * 0.62, 1.0, macro_grad.y + micro_slope.y * 0.62));
	NORMAL = normalize((VIEW_MATRIX * vec4(local_n, 0.0)).xyz);

	// 3. Linear underwater thickness from Forward+ depth texture.
	float scene_depth_raw = texture(depth_texture, SCREEN_UV).r;
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, scene_depth_raw);
	vec4 view_scene = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	view_scene.xyz /= view_scene.w;
	float linear_depth = max(0.0, VERTEX.z - view_scene.z);

	// 4. Screen-space refraction driven by blended normal maps (guarded against above-water bleed).
	vec2 refract_offset = local_n.xz * 0.028 * clamp(linear_depth * 2.2, 0.0, 1.0);
	vec2 refract_uv = clamp(SCREEN_UV + refract_offset, vec2(0.002), vec2(0.998));
	float refr_depth_raw = texture(depth_texture, refract_uv).r;
	vec3 refr_ndc = vec3(refract_uv * 2.0 - 1.0, refr_depth_raw);
	vec4 refr_view = INV_PROJECTION_MATRIX * vec4(refr_ndc, 1.0);
	refr_view.xyz /= refr_view.w;
	float refr_linear_depth = VERTEX.z - refr_view.z;
	if (refr_linear_depth < 0.0) {
		refract_uv = SCREEN_UV;
		refr_linear_depth = linear_depth;
	}
	vec3 underwater_bg = texture(screen_texture, refract_uv).rgb;

	// 5. Beer-Lambert depth absorption: crystal clear at shallow edges -> vibrant translucent cyan-blue.
	vec3 absorption_coeff = vec3(2.35, 0.52, 0.28);
	vec3 transmittance = exp(-max(0.0, refr_linear_depth) * absorption_coeff);
	float depth_t = 1.0 - exp(-max(0.0, refr_linear_depth) * 2.5);
	vec3 deep_scatter = mix(shallow_color, deep_color, clamp(depth_t, 0.0, 1.0)) * (1.0 - transmittance);
	vec3 refracted_water = underwater_bg * transmittance + deep_scatter * 0.88;

	// 6. Sparing, crisp organic bubbly foam (faded at shallow water levels so floor grates stay clear).
	float fn_a = texture(foam_noise_tex, xz * 0.45 + vec2(t * 0.055, -t * 0.038)).r;
	float fn_b = texture(foam_noise_tex, xz * 1.05 + vec2(-t * 0.082, t * 0.064)).r;
	float foam_pattern = fn_a * 0.6 + fn_b * 0.4;
	float bubbly_mask = smoothstep(0.50, 0.84, foam_pattern);
	float fine_bubbles = smoothstep(0.58, 0.88, fn_b);
	float shallow_fade = smoothstep(0.08, 0.38, water_level);

	// Tight wall, bulkhead, and prop meniscus edges only.
	float edge_x = hull_half_extents.x - abs(xz.x);
	float edge_z = hull_half_extents.y - abs(xz.y);
	float wall_dist = min(edge_x, edge_z);
	float bulkhead_x = abs(xz.x - 1.5);
	float bulkhead_z = max(0.0, 0.9 - abs(xz.y));
	float min_edge = min(wall_dist, length(vec2(bulkhead_x, bulkhead_z)));

	float wall_meniscus = smoothstep(0.14, 0.015, min_edge) * (0.25 + 0.75 * bubbly_mask) * shallow_fade;
	float prop_meniscus = smoothstep(0.065, 0.008, linear_depth) * (0.20 + 0.80 * bubbly_mask) * shallow_fade;
	float crest_foam = smoothstep(0.055, 0.11, v_wave_height) * bubbly_mask * 0.35 * shallow_fade;
	float wake_foam = v_wake_foam * (0.25 + 0.75 * bubbly_mask + 0.20 * fine_bubbles) * smoothstep(0.03, 0.22, water_level);
	float leak_foam = v_leak_foam * (0.30 + 0.70 * bubbly_mask + 0.20 * fine_bubbles);

	float foam = clamp((wall_meniscus * 0.38 + prop_meniscus * 0.30 + crest_foam + wake_foam + leak_foam) * (1.0 - pump_drain_factor * 0.45), 0.0, 0.78);

	// 7. Crisp Fresnel specular highlights for orange wall lights, warning lights & reactor glow.
	float ndotv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fresnel = pow(1.0 - ndotv, 4.0);
	vec3 sky_reflect = mix(vec3(0.08, 0.24, 0.35), vec3(0.38, 0.68, 0.80), fresnel);

	vec3 final_color = mix(refracted_water, sky_reflect, fresnel * 0.58);
	final_color = mix(final_color, foam_color, foam * 0.78);

	float edge_alpha = smoothstep(0.0, 0.025, linear_depth);

	ALBEDO = final_color;
	ROUGHNESS = mix(0.03, 0.32, foam);
	METALLIC = 0.06;
	SPECULAR = 1.0;
	ALPHA = clamp(max(edge_alpha, foam), 0.0, 1.0);
}
