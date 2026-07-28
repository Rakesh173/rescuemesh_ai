#!/usr/bin/env python3
"""Train the RescueMesh AI priority model and export it to TensorFlow Lite.

Trains a small text classifier on the same labeled dataset the app bundles
(assets/ml/priority_dataset.csv) and writes:

    assets/ml/priority_model.tflite   - quantized TFLite model
    assets/ml/priority_vocab.txt      - vocabulary (one token per line)

The app currently trains a Naive Bayes model on-device from the CSV.
To switch to this TFLite model instead:
  1. pip install tensorflow
  2. python ml/train_priority_model.py
  3. add `tflite_flutter` to pubspec.yaml and register both output assets
  4. implement PriorityClassifier with an Interpreter that tokenizes using
     priority_vocab.txt and runs the model (same interface as NaiveBayes)

Labels: 0 = Critical (P1), 1 = High (P2), 2 = Medium (P3), 3 = Low (P4)
"""

import csv
import pathlib
import sys

try:
    import numpy as np
    import tensorflow as tf
except ImportError:
    sys.exit("TensorFlow is required: pip install tensorflow")

ROOT = pathlib.Path(__file__).resolve().parent.parent
DATASET = ROOT / "assets" / "ml" / "priority_dataset.csv"
MODEL_OUT = ROOT / "assets" / "ml" / "priority_model.tflite"
VOCAB_OUT = ROOT / "assets" / "ml" / "priority_vocab.txt"

VOCAB_SIZE = 600
NUM_CLASSES = 4
EPOCHS = 60


def load_dataset():
    texts, labels = [], []
    with open(DATASET, newline="", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            texts.append(row["text"].strip().lower())
            labels.append(int(row["label"]))
    return texts, np.array(labels)


def main():
    texts, labels = load_dataset()
    print(f"Loaded {len(texts)} labeled messages from {DATASET.name}")

    vectorizer = tf.keras.layers.TextVectorization(
        max_tokens=VOCAB_SIZE, output_mode="multi_hot"
    )
    vectorizer.adapt(texts)

    x = vectorizer(tf.constant(texts))

    model = tf.keras.Sequential(
        [
            tf.keras.layers.Input(shape=(x.shape[1],)),
            tf.keras.layers.Dense(32, activation="relu"),
            tf.keras.layers.Dropout(0.3),
            tf.keras.layers.Dense(NUM_CLASSES, activation="softmax"),
        ]
    )
    model.compile(
        optimizer="adam",
        loss="sparse_categorical_crossentropy",
        metrics=["accuracy"],
    )
    model.fit(x.numpy(), labels, epochs=EPOCHS, verbose=0)

    loss, acc = model.evaluate(x.numpy(), labels, verbose=0)
    print(f"Training accuracy: {acc:.2%}")

    converter = tf.lite.TFLiteConverter.from_keras_model(model)
    converter.optimizations = [tf.lite.Optimize.DEFAULT]
    MODEL_OUT.write_bytes(converter.convert())
    print(f"Wrote {MODEL_OUT}")

    vocab = vectorizer.get_vocabulary()
    VOCAB_OUT.write_text("\n".join(vocab), encoding="utf-8")
    print(f"Wrote {VOCAB_OUT} ({len(vocab)} tokens)")


if __name__ == "__main__":
    main()
