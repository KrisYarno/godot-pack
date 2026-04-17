# test_math.gd — second test suite, all passing. Exercises the
# JUnit parser's ability to aggregate multiple testsuites into one
# report.

extends GutTest


func test_vector2_length():
	var v := Vector2(3, 4)
	assert_almost_eq(v.length(), 5.0, 0.0001, "3-4-5 triangle")


func test_float_comparison():
	assert_almost_eq(0.1 + 0.2, 0.3, 0.0001, "floating point epsilon comparison")
