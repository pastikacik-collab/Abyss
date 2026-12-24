shader_type canvas_item;
// A picture printed in black ink: no colour, slightly lighter so dark guns keep their detail.

void fragment() {
	float grey = dot(COLOR.rgb, vec3(0.299, 0.587, 0.114));
	COLOR.rgb = vec3(0.07, 0.075, 0.05) + pow(grey, 0.85) * 0.9;
}
