import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rescuemesh_ai/ai/naive_bayes_classifier.dart';
import 'package:rescuemesh_ai/ai/priority_classifier.dart';
import 'package:rescuemesh_ai/models/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NaiveBayesClassifier (bundled dataset)', () {
    late NaiveBayesClassifier model;

    setUpAll(() async {
      final csv =
          await rootBundle.loadString('assets/ml/priority_dataset.csv');
      model = NaiveBayesClassifier.fromCsv(csv);
    });

    test('classifies unseen messages by learned word statistics', () {
      // None of these sentences appear verbatim in the dataset.
      expect(
        model.classify('my sister is trapped and bleeding please hurry').priority,
        MessagePriority.critical,
      );
      expect(
        model.classify('the camp needs water and food for the children').priority,
        MessagePriority.high,
      );
      expect(
        model.classify('update we reached the shelter everyone is safe').priority,
        MessagePriority.medium,
      );
      expect(
        model.classify('thanks a lot see you').priority,
        MessagePriority.low,
      );
    });

    test('reports a usable confidence score', () {
      final result = model.classify('house on fire people trapped inside');
      expect(result.priority, MessagePriority.critical);
      expect(result.confidence, greaterThan(0.5));
    });

    test('message with no known words defaults to medium, low confidence',
        () {
      final result = model.classify('xyzzy qwerty');
      expect(result.priority, MessagePriority.medium);
      expect(result.confidence, lessThan(0.5));
    });
  });

  group('KeywordClassifier fallback', () {
    const fallback = KeywordClassifier();

    test('still ranks obvious emergencies first', () {
      expect(fallback.classify('help we are trapped').priority,
          MessagePriority.critical);
      expect(fallback.classify('need food and shelter').priority,
          MessagePriority.high);
      expect(fallback.classify('we are safe').priority,
          MessagePriority.medium);
      expect(
          fallback.classify('good night').priority, MessagePriority.low);
    });
  });
}
