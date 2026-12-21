import 'package:flutter_test/flutter_test.dart';

import 'engine_analysis_check.dart' as analysis_check;
import 'engine_check.dart' as check;
import 'engine_eight_wildcard_check.dart' as eight_wildcard_check;
import 'engine_rule_check.dart' as rule_check;
import 'engine_tracker_check.dart' as tracker_check;
import 'engine_wildcard_check.dart' as wildcard_check;

void main() {
  test('engine_analysis_check', analysis_check.main);
  test('engine_check', check.main);
  test('engine_eight_wildcard_check', eight_wildcard_check.main);
  test('engine_rule_check', rule_check.main);
  test('engine_tracker_check', tracker_check.main);
  test('engine_wildcard_check', wildcard_check.main);
}
