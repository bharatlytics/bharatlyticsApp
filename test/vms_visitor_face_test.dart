import 'package:bharatlytics_mobile/providers/vms_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('VmsProvider.visitorHasFace', () {
    test('server embedding flag wins over a photo', () {
      expect(VmsProvider.visitorHasFace({'hasFaceEmbedding': false, 'photoUrl': '/x.jpg'}), isFalse);
      expect(VmsProvider.visitorHasFace({'hasFaceEmbedding': true}), isTrue);
    });

    test('embedding state', () {
      expect(VmsProvider.visitorHasFace({'embeddingState': 'not_formed', 'photoUrl': '/x.jpg'}), isFalse);
      expect(VmsProvider.visitorHasFace({'embeddingState': 'formed'}), isTrue);
      expect(VmsProvider.visitorHasFace({'embeddingState': 'pending_approval'}), isTrue);
      expect(VmsProvider.visitorHasFace({'embedding_arcface': [0.1], 'embeddingState': 'not_formed'}), isTrue);
    });

    test('falls back to photo presence (lookup responses)', () {
      expect(VmsProvider.visitorHasFace({'photoUrl': '/x.jpg'}), isTrue);
      expect(VmsProvider.visitorHasFace({'photoUrl': '  '}), isFalse);
      expect(VmsProvider.visitorHasFace(null), isFalse);
    });
  });

  test('visitorProfilePayload keeps fields PUT would wipe, skips blanks', () {
    final p = VmsProvider.visitorProfilePayload({
      'name': 'Asha',
      'visitorMobile': '9876543210',
      'idType': 'aadhaar',
      'idNumber': '1234',
      'belongings': 'Laptop',
      'email': '',
      'embedding_arcface': [0.1],
    });
    expect(p, {
      'visitorName': 'Asha',
      'name': 'Asha',
      'phone': '9876543210',
      'idType': 'aadhaar',
      'idNumber': '1234',
      'belongings': 'Laptop',
    });
  });
}
