# test_example.gd — sample GUT tests for godot-pack-test development.
#
# Deliberately includes one passing test, one failing test, and one
# pending test so the JUnit XML parser has all three classifications
# to chew on.

extends GutTest


func test_passing_basic_arithmetic():
	assert_eq(1 + 1, 2, "addition should work")


func test_passing_string_concat():
	var s := "hello" + " " + "world"
	assert_eq(s, "hello world", "string concat should work")
	assert_true(s.length() > 0, "concatenated string should be non-empty")


func test_failing_intentional():
	# This test fails on purpose so godot-pack-test's parser has a
	# failure case to exercise. Flip the expected value to make it
	# pass if you want a clean-tests integration run.
	assert_eq(2 + 2, 5, "intentional failure: 2+2 is not 5")


func test_pending_not_implemented():
	pending("intentional pending: exercises GUT's skipped-test path")
