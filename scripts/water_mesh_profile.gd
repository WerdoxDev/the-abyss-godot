extends RefCounted

## Project a mesh along X, storing the outermost X limits at each YZ texel.
static func bake(mesh: Mesh, size: Vector2i) -> Image:
	var bounds := mesh.get_aabb()
	var corner := Vector2(bounds.position.y, bounds.position.z)
	var extent := Vector2(bounds.size.y, bounds.size.z)

	# Reversed limits mark texels with no mesh at that height and length.
	var profile := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGF)
	profile.fill(Color(bounds.end.x, bounds.position.x, 0.0))
	var scale := Vector2(size) / extent
	var faces := mesh.get_faces()
	for index in range(0, faces.size(), 3):
		var first := faces[index]
		var second := faces[index + 1]
		var third := faces[index + 2]
		var a := (Vector2(first.y, first.z) - corner) * scale
		var b := (Vector2(second.y, second.z) - corner) * scale
		var c := (Vector2(third.y, third.z) - corner) * scale
		var ab := b - a
		var ac := c - a
		var area := ab.cross(ac)
		if is_zero_approx(area):
			continue

		var begin := Vector2i(a.min(b).min(c).floor()).max(Vector2i.ZERO)
		var end := Vector2i(a.max(b).max(c).ceil()).min(size)
		for row in range(begin.y, end.y):
			for column in range(begin.x, end.x):
				var offset := Vector2(column + 0.5, row + 0.5) - a
				var u := offset.cross(ac) / area
				var v := ab.cross(offset) / area
				if u < -0.00001 or v < -0.00001 or u + v > 1.00001:
					continue

				var x := first.x + u * (second.x - first.x) + v * (third.x - first.x)
				var limits := profile.get_pixel(column, row)
				profile.set_pixel(column, row, Color(minf(limits.r, x), maxf(limits.g, x), 0.0))

	return profile
