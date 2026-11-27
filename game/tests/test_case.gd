extends RefCounted
## Base class for headless tests. Failures are collected, not thrown.

var failures: Array[String] = []
var tree: SceneTree
var expected_errors: Array[String] = []   # substrings of engine errors this test expects

func expect_error(substring: String) -> void:
	expected_errors.append(substring)

func assert_true(cond: bool, msg: String = "") -> void:
	if not cond:
		failures.append("assert_true failed: " + msg)

func assert_false(cond: bool, msg: String = "") -> void:
	if cond:
		failures.append("assert_false failed: " + msg)

func assert_eq(a, b, msg: String = "") -> void:
	if a != b:
		failures.append("assert_eq failed: %s (got %s, expected %s)" % [msg, str(a), str(b)])

func assert_near(a: float, b: float, eps: float, msg: String = "") -> void:
	if absf(a - b) > eps:
		failures.append("assert_near failed: %s (got %f, expected %f ± %f)" % [msg, a, b, eps])
