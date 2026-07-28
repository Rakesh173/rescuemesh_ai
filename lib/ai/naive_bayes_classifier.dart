import 'dart:math';

import '../models/models.dart';
import 'priority_classifier.dart';

/// Multinomial Naive Bayes text classifier with Laplace smoothing.
///
/// Trains on-device in milliseconds from the bundled labeled dataset
/// (assets/ml/priority_dataset.csv) and generalizes to unseen messages
/// through word statistics — unlike the keyword fallback, it weighs
/// every word it has ever seen in context.
///
/// The same dataset feeds ml/train_priority_model.py, which exports a
/// TensorFlow Lite model for the planned tflite_flutter upgrade.
class NaiveBayesClassifier implements PriorityClassifier {
  NaiveBayesClassifier._(
    this._classLogPrior,
    this._wordLogLikelihood,
    this._vocabulary,
  );

  @override
  String get name => 'Naive Bayes (on-device)';

  /// log P(class)
  final List<double> _classLogPrior;

  /// word -> per-class log P(word|class)
  final Map<String, List<double>> _wordLogLikelihood;

  final Set<String> _vocabulary;

  static const _stopwords = {
    'a', 'an', 'the', 'is', 'am', 'are', 'was', 'were', 'be', 'been',
    'i', 'we', 'you', 'he', 'she', 'it', 'they', 'my', 'our', 'your',
    'at', 'in', 'on', 'to', 'of', 'and', 'or', 'for', 'with', 'from',
    'this', 'that', 'there', 'here', 'have', 'has', 'had', 'will',
  };

  static List<String> tokenize(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z\s]'), ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.length > 1 && !_stopwords.contains(w))
      .toList();

  /// Trains from (text, priority) pairs.
  factory NaiveBayesClassifier.train(
      List<(String, MessagePriority)> samples) {
    const numClasses = 4;
    final docCount = List<int>.filled(numClasses, 0);
    final wordCount = List<int>.filled(numClasses, 0);
    final counts = <String, List<int>>{};

    for (final (text, priority) in samples) {
      final c = priority.index;
      docCount[c]++;
      for (final word in tokenize(text)) {
        counts.putIfAbsent(word, () => List.filled(numClasses, 0));
        counts[word]![c]++;
        wordCount[c]++;
      }
    }

    final total = samples.length;
    final vocabSize = counts.length;
    final logPrior = [
      for (var c = 0; c < numClasses; c++)
        log((docCount[c] + 1) / (total + numClasses)),
    ];
    final logLikelihood = counts.map((word, perClass) => MapEntry(word, [
          for (var c = 0; c < numClasses; c++)
            log((perClass[c] + 1) / (wordCount[c] + vocabSize)),
        ]));

    return NaiveBayesClassifier._(
        logPrior, logLikelihood, counts.keys.toSet());
  }

  /// Parses the bundled CSV ("text,label" per line, label 0–3).
  factory NaiveBayesClassifier.fromCsv(String csv) {
    final samples = <(String, MessagePriority)>[];
    for (final line in csv.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('text,')) continue;
      final comma = trimmed.lastIndexOf(',');
      if (comma == -1) continue;
      final label = int.tryParse(trimmed.substring(comma + 1).trim());
      if (label == null || label < 0 || label > 3) continue;
      var text = trimmed.substring(0, comma).trim();
      if (text.startsWith('"') && text.endsWith('"')) {
        text = text.substring(1, text.length - 1);
      }
      samples.add((text, MessagePriority.values[label]));
    }
    if (samples.length < 8) {
      throw const FormatException('priority dataset too small');
    }
    return NaiveBayesClassifier.train(samples);
  }

  @override
  PriorityResult classify(String text) {
    final words =
        tokenize(text).where(_vocabulary.contains).toList();

    final scores = List<double>.of(_classLogPrior);
    for (final word in words) {
      final likelihood = _wordLogLikelihood[word]!;
      for (var c = 0; c < scores.length; c++) {
        scores[c] += likelihood[c];
      }
    }

    // Softmax over log scores -> confidence.
    final maxScore = scores.reduce(max);
    final exps = scores.map((s) => exp(s - maxScore)).toList();
    final sum = exps.reduce((a, b) => a + b);
    var best = 0;
    for (var c = 1; c < scores.length; c++) {
      if (scores[c] > scores[best]) best = c;
    }

    // No known words at all: too little evidence, default to medium
    // so an unintelligible message is neither buried nor jumps the queue.
    if (words.isEmpty) {
      return const PriorityResult(MessagePriority.medium, 0.25);
    }

    return PriorityResult(
        MessagePriority.values[best], exps[best] / sum);
  }
}
