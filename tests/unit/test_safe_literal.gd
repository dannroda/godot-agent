extends "test_case.gd"
## Analizador seguro de literales sin str_to_var().

const SafeLiteral := preload("res://addons/forge_anvil_common/core/safe_literal.gd")


func test_valid_constructors_and_json() -> void:
	assert_eq(SafeLiteral.parse("Vector2(1, 2)", TYPE_VECTOR2), Vector2(1, 2), "Vector2")
	assert_eq(SafeLiteral.parse("Vector2i(3, 4)", TYPE_VECTOR2I), Vector2i(3, 4), "Vector2i")
	assert_eq(SafeLiteral.parse("Vector3(1, 2, 3)", TYPE_VECTOR3), Vector3(1, 2, 3), "Vector3")
	assert_eq(SafeLiteral.parse("Color(1, 0, 0, 0.5)", TYPE_COLOR), Color(1, 0, 0, 0.5), "Color")
	assert_eq(SafeLiteral.parse("Rect2(0, 0, 10, 20)", TYPE_RECT2), Rect2(0, 0, 10, 20), "Rect2")
	assert_eq(SafeLiteral.parse("[1, 2]", TYPE_ARRAY), [1.0, 2.0], "JSON array")
	assert_eq(SafeLiteral.parse('{"a": 1}', TYPE_DICTIONARY), {"a": 1.0}, "JSON dict")


func test_rejects_objects_and_type_mismatches() -> void:
	var obj := 'Object(GDScript,"script/source":"@tool\\nextends Node")'
	assert_eq(SafeLiteral.parse(obj, TYPE_NIL), null, "rechaza Object(...) en TYPE_NIL")
	assert_eq(SafeLiteral.parse(obj, TYPE_OBJECT), null, "rechaza Object(...) en TYPE_OBJECT")
	assert_eq(SafeLiteral.parse("[%s]" % obj, TYPE_ARRAY), null, "rechaza Object(...) en Array JSON")
	assert_eq(SafeLiteral.parse("Vector2(1, 2)", TYPE_VECTOR3), null, "rechaza tipo distinto")
	assert_eq(SafeLiteral.parse("Vector2(1)", TYPE_VECTOR2), null, "rechaza aridad incorrecta")
