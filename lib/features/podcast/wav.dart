// 16-bit PCM helpers for the podcast (pure Dart): read the WAVs Google TTS writes, resample/downmix to the
// episode format (24 kHz mono, podcast-p0.md "Format"), mix speech over a music fade, write WAV.
import 'dart:math' as math;
import 'dart:typed_data';

const episodeRate = 24000;

class Pcm {
  Pcm(this.samples, this.rate);
  final Int16List samples; // mono
  final int rate;
  double get seconds => samples.length / rate;
}

/// Parses a PCM WAV (16-bit, any rate/channels) into mono samples. Throws [FormatException] otherwise.
Pcm readWav(Uint8List bytes) {
  if (bytes.length < 44) throw const FormatException('WAV too short');
  final b = ByteData.sublistView(bytes);
  String id(int o) => String.fromCharCodes(bytes.sublist(o, o + 4));
  if (id(0) != 'RIFF' || id(8) != 'WAVE') throw const FormatException('not a WAV');
  var o = 12, channels = 1, rate = episodeRate, bits = 16;
  int? dataOff, dataLen;
  while (o + 8 <= bytes.length) {
    final cid = id(o);
    var len = b.getUint32(o + 4, Endian.little);
    if (cid == 'fmt ') {
      final fmt = b.getUint16(o + 8, Endian.little);
      channels = b.getUint16(o + 10, Endian.little);
      rate = b.getUint32(o + 12, Endian.little);
      bits = b.getUint16(o + 22, Endian.little);
      if (fmt != 1 && fmt != 0xFFFE) throw FormatException('WAV format $fmt is not PCM');
    } else if (cid == 'data') {
      // streaming writers leave 0 / 0xFFFFFFFF here: take the rest of the file
      if (len == 0 || o + 8 + len > bytes.length) len = bytes.length - o - 8;
      dataOff = o + 8;
      dataLen = len;
      break;
    }
    o += 8 + len + (len.isOdd ? 1 : 0);
  }
  if (dataOff == null || bits != 16 || channels < 1) throw FormatException('unsupported WAV ($bits-bit, $channels ch)');
  final frames = dataLen! ~/ (2 * channels);
  final out = Int16List(frames);
  for (var f = 0; f < frames; f++) {
    var sum = 0;
    for (var c = 0; c < channels; c++) {
      sum += b.getInt16(dataOff + 2 * (f * channels + c), Endian.little);
    }
    out[f] = sum ~/ channels;
  }
  return Pcm(out, rate);
}

/// Linear-interpolation resample (speech and music only; good enough at 22-48 kHz).
Pcm resample(Pcm p, [int to = episodeRate]) {
  if (p.rate == to || p.samples.isEmpty) return Pcm(p.samples, to);
  final n = (p.samples.length * to / p.rate).floor();
  final out = Int16List(n);
  final step = p.rate / to;
  for (var i = 0; i < n; i++) {
    final x = i * step;
    final i0 = x.floor();
    final i1 = math.min(i0 + 1, p.samples.length - 1);
    final fr = x - i0;
    out[i] = (p.samples[i0] * (1 - fr) + p.samples[i1] * fr).round();
  }
  return Pcm(out, to);
}

Int16List silence(int ms, [int rate = episodeRate]) => Int16List(rate * ms ~/ 1000);

/// Music with speech laid over it from [speechAt] seconds. The music is ducked under the speech
/// ([duck], fading in over 0.3 s) and the result runs to whichever ends later.
Int16List mixOver(Int16List music, Int16List speech, double speechAt,
    {double duck = 0.45, int rate = episodeRate}) {
  final start = (speechAt * rate).round().clamp(0, music.length);
  final len = math.max(music.length, start + speech.length);
  final out = Int16List(len);
  final ramp = (0.3 * rate).round();
  for (var i = 0; i < len; i++) {
    var m = i < music.length ? music[i].toDouble() : 0.0;
    if (i >= start) {
      final k = math.min(1.0, (i - start) / ramp);
      m *= 1 - (1 - duck) * k;
    }
    final s = i >= start && i - start < speech.length ? speech[i - start] : 0;
    out[i] = (m + s).round().clamp(-32768, 32767);
  }
  return out;
}

Int16List concat(List<Int16List> parts) {
  final out = Int16List(parts.fold(0, (a, p) => a + p.length));
  var o = 0;
  for (final p in parts) {
    out.setRange(o, o + p.length, p);
    o += p.length;
  }
  return out;
}

Uint8List writeWav(Int16List samples, [int rate = episodeRate]) {
  final data = samples.length * 2;
  final b = ByteData(44 + data);
  void s(int o, String v) {
    for (var i = 0; i < 4; i++) {
      b.setUint8(o + i, v.codeUnitAt(i));
    }
  }

  s(0, 'RIFF');
  b.setUint32(4, 36 + data, Endian.little);
  s(8, 'WAVE');
  s(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little); // PCM
  b.setUint16(22, 1, Endian.little); // mono
  b.setUint32(24, rate, Endian.little);
  b.setUint32(28, rate * 2, Endian.little);
  b.setUint16(32, 2, Endian.little);
  b.setUint16(34, 16, Endian.little);
  s(36, 'data');
  b.setUint32(40, data, Endian.little);
  final out = b.buffer.asUint8List();
  out.setRange(44, 44 + data, samples.buffer.asUint8List(samples.offsetInBytes, data));
  return out;
}
