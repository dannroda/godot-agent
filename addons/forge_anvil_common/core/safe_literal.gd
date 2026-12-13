extends RefCounted
## Analiza literales de valores de Godot ("Vector2(1, 2)", "Color(1, 0, 0, 1)", JSON "[1, 2]") sin
## usar `str_to_var()`, que en Godot 4 puede instanciar `Object(...)` con scripts embebidos.

static var _ctor_regex: RegEx


static func parse(raw: String, expected_type: int) -> Variant:
	var text := raw.strip_edges()
	if text.is_empty():
		return null
	if text.begins_with("[") or text.begins_with("{"):
		var json := JSON.new()
		if json.parse(text) == OK and json.data != null and (expected_type == TYPE_NIL or typeof(json.data) == expected_type):
			return json.data
		return null
	var regex := _get_ctor_regex()
	var m := regex.search(text)
	if m == null:
		return null
	var ctor := m.get_string(1)
	var nums := _parse_numbers(m.get_string(2))
	if nums.is_empty():
		return null
	var value: Variant = _construct(ctor, nums)
	if value == null:
		return null
	if expected_type != TYPE_NIL and typeof(value) != expected_type:
		return null
	return value


static func _get_ctor_regex() -> RegEx:
	if _ctor_regex == null:
		_ctor_regex = RegEx.new()
		_ctor_regex.compile("^([A-Za-z0-9_]+)\\(([-+0-9eE.,\\s]+)\\)$")
	return _ctor_regex


static func _parse_numbers(body: String) -> PackedFloat64Array:
	var nums := PackedFloat64Array()
	for part: String in body.split(","):
		var token := part.strip_edges()
		if not token.is_valid_float():
			return PackedFloat64Array()
		nums.append(float(token))
	return nums


static func _construct(ctor: String, n: PackedFloat64Array) -> Variant:
	match ctor:
		"Vector2":
			return Vector2(n[0], n[1]) if n.size() == 2 else null
		"Vector2i":
			return Vector2i(int(n[0]), int(n[1])) if n.size() == 2 else null
		"Vector3":
			return Vector3(n[0], n[1], n[2]) if n.size() == 3 else null
		"Vector3i":
			return Vector3i(int(n[0]), int(n[1]), int(n[2])) if n.size() == 3 else null
		"Vector4":
			return Vector4(n[0], n[1], n[2], n[3]) if n.size() == 4 else null
		"Vector4i":
			return Vector4i(int(n[0]), int(n[1]), int(n[2]), int(n[3])) if n.size() == 4 else null
		"Rect2":
			return Rect2(n[0], n[1], n[2], n[3]) if n.size() == 4 else null
		"Rect2i":
			return Rect2i(int(n[0]), int(n[1]), int(n[2]), int(n[3])) if n.size() == 4 else null
		"Color":
			return Color(n[0], n[1], n[2], n[3] if n.size() == 4 else 1.0) if n.size() in [3, 4] else null
		"Quaternion":
			return Quaternion(n[0], n[1], n[2], n[3]) if n.size() == 4 else null
		"Plane":
			return Plane(n[0], n[1], n[2], n[3]) if n.size() == 4 else null
		"Basis":
			return Basis(Vector3(n[0], n[1], n[2]), Vector3(n[3], n[4], n[5]), Vector3(n[6], n[7], n[8])) if n.size() == 9 else null
		"Transform2D":
			return Transform2D(Vector2(n[0], n[1]), Vector2(n[2], n[3]), Vector2(n[4], n[5])) if n.size() == 6 else null
		"Transform3D":
			return Transform3D(Vector3(n[0], n[1], n[2]), Vector3(n[3], n[4], n[5]), Vector3(n[6], n[7], n[8]), Vector3(n[9], n[10], n[11])) if n.size() == 12 else null
		"AABB":
			return AABB(Vector3(n[0], n[1], n[2]), Vector3(n[3], n[4], n[5])) if n.size() == 6 else null
	return null
