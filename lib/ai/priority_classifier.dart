import '../models/models.dart';

/// Result of classifying one message.
class PriorityResult {
  const PriorityResult(this.priority, this.confidence);

  final MessagePriority priority;

  /// 0.0 – 1.0 probability the model assigns to [priority].
  final double confidence;
}

/// On-device urgency classifier for the Intelligent Communication Module.
///
/// Implementations:
///  - [NaiveBayesClassifier]: trained from the bundled labeled dataset
///  - [KeywordClassifier]: rule-based fallback if the dataset is missing
abstract class PriorityClassifier {
  String get name;

  PriorityResult classify(String text);
}

/// Rule-based fallback using urgency keyword lists.
class KeywordClassifier implements PriorityClassifier {
  const KeywordClassifier();

  @override
  String get name => 'Keyword rules (fallback)';

  static const _critical = ['help', 'sos', 'trapped', 'injured', 'bleeding',
      'emergency', 'urgent', 'drowning', 'fire'];
  static const _high = ['medical', 'food', 'water', 'shelter', 'rescue',
      'stuck', 'evacuate', 'missing'];
  static const _medium = ['safe', 'status', 'update', 'location', 'moving'];

  @override
  PriorityResult classify(String text) {
    final t = text.toLowerCase();
    if (_critical.any(t.contains)) {
      return const PriorityResult(MessagePriority.critical, 1.0);
    }
    if (_high.any(t.contains)) {
      return const PriorityResult(MessagePriority.high, 1.0);
    }
    if (_medium.any(t.contains)) {
      return const PriorityResult(MessagePriority.medium, 1.0);
    }
    return const PriorityResult(MessagePriority.low, 1.0);
  }
}
