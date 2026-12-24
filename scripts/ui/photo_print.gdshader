shader_type canvas_item;
// Prints a live picture like an old, slightly brown black-and-white photo.

void fragment() {
	float grey = dot(COLOR.rgb, vec3(0.299, 0.587, 0.114));
	grey = clamp((grey - 0.04) * 1.2, 0.0, 1.0);
	COLOR.rgb = grey * vec3(0.93, 0.88, 0.76) + vec3(0.04, 0.03, 0.024);
}
