import 'package:flutter_test/flutter_test.dart';

import '../tool/test_miau_travel_handoff.dart';

void main() {
  test(
    'Versioned handoff round-trip and rejection tests',
    runHandoffContractTests,
  );
}
