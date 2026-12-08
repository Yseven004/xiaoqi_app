import 'dart:isolate';
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

typedef OfflineSpeechModel = ({String model, String tokens});

/// Runs the already verified local model outside the UI isolate.
Future<String> transcribeOfflineSpeech(
  OfflineSpeechModel model,
  Uint8List pcm,
) {
  if (pcm.length < 2) return Future.value('');
  final audio = TransferableTypedData.fromList([pcm]);
  return Isolate.run(() => _decode(model, audio));
}

String _decode(OfflineSpeechModel model, TransferableTypedData audio) {
  const sampleRate = 16000;
  const paddingSamples = 8000;
  final bytes = audio.materialize().asByteData();
  final sampleCount = bytes.lengthInBytes ~/ 2;
  final samples = Float32List(sampleCount + paddingSamples);
  for (var i = 0; i < sampleCount; i++) {
    samples[i] = bytes.getInt16(i * 2, Endian.little) / 32768.0;
  }

  sherpa.initBindings();
  final recognizer = sherpa.OnlineRecognizer(
    sherpa.OnlineRecognizerConfig(
      model: sherpa.OnlineModelConfig(
        zipformer2Ctc: sherpa.OnlineZipformer2CtcModelConfig(
          model: model.model,
        ),
        tokens: model.tokens,
        numThreads: 2,
        provider: 'cpu',
        debug: false,
      ),
      enableEndpoint: false,
    ),
  );
  try {
    final stream = recognizer.createStream();
    try {
      stream.acceptWaveform(samples: samples, sampleRate: sampleRate);
      stream.inputFinished();
      while (recognizer.isReady(stream)) {
        recognizer.decode(stream);
      }
      return recognizer.getResult(stream).text.trim();
    } finally {
      stream.free();
    }
  } finally {
    recognizer.free();
  }
}
