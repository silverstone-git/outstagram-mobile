package com.cyto.outstagram

import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Parcelable
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import java.io.BufferedOutputStream
import java.io.FileOutputStream
import java.nio.ByteOrder
import android.os.Build
import android.provider.MediaStore
import android.widget.Toast
import androidx.media3.common.util.UnstableApi
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// AudioServiceActivity (a FlutterActivity with a cached engine) is what just_audio_background needs for the
// podcast player's media session (docs/podcast-p0.md "Manifest").
class MainActivity : AudioServiceActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        dropUnreadableShares(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        dropUnreadableShares(intent)
        super.onNewIntent(intent)
    }

    /**
     * receive_sharing_intent reads shared files (MediaMetadataRetriever, file paths) without a try/catch, so a
     * share we can't open (revoked permission, deleted file, bad URI) crashed the app at launch (phone QA
     * 2026-12-22). Keep only the streams we can actually open; the rest of the share (text) still goes through.
     */
    private fun dropUnreadableShares(intent: Intent?) {
        if (intent == null || !intent.hasExtra(Intent.EXTRA_STREAM)) return
        when (intent.action) {
            Intent.ACTION_SEND -> if (!canOpen(stream(intent))) intent.removeExtra(Intent.EXTRA_STREAM)
            Intent.ACTION_SEND_MULTIPLE -> {
                val all = streams(intent)
                val good = ArrayList<Uri>(all.filter { canOpen(it) })
                if (good.size != all.size) {
                    if (good.isEmpty()) intent.removeExtra(Intent.EXTRA_STREAM)
                    else intent.putParcelableArrayListExtra(Intent.EXTRA_STREAM, good)
                }
            }
        }
    }

    private fun canOpen(uri: Uri?): Boolean = uri != null && try {
        contentResolver.openFileDescriptor(uri, "r")?.use { true } ?: false
    } catch (e: Exception) {
        false
    }

    @Suppress("DEPRECATION")
    private fun stream(intent: Intent): Uri? = try {
        intent.getParcelableExtra<Parcelable>(Intent.EXTRA_STREAM) as? Uri
    } catch (e: Exception) {
        null
    }

    @Suppress("DEPRECATION")
    private fun streams(intent: Intent): List<Uri> = try {
        intent.getParcelableArrayListExtra<Parcelable>(Intent.EXTRA_STREAM)?.filterIsInstance<Uri>() ?: emptyList()
    } catch (e: Exception) {
        emptyList()
    }

    @UnstableApi
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Video compression before upload (VideoCompressor.kt, docs/next-plan.md B).
        VideoCompressor(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        // Podcast chapters WAV -> AAC (AudioEncoder.kt, docs/podcast.md P3).
        AudioEncoder(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        // Small platform facts/actions the Dart side needs (lib/core/platform.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "outstagram/platform").setMethodCallHandler { call, result ->
            when (call.method) {
                "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                "toast" -> {
                    Toast.makeText(applicationContext, call.arguments as String, Toast.LENGTH_LONG).show()
                    result.success(null)
                }
                // Writes a file to the public Downloads folder (MediaStore, Android 10+; no permission needed).
                "saveToDownloads" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                        result.success(null) // caller falls back to the share sheet
                        return@setMethodCallHandler
                    }
                    try {
                        val name = call.argument<String>("name")!!
                        val mime = call.argument<String>("mime") ?: "application/octet-stream"
                        val bytes = call.argument<ByteArray>("bytes")!!
                        val values = ContentValues().apply {
                            put(MediaStore.Downloads.DISPLAY_NAME, name)
                            put(MediaStore.Downloads.MIME_TYPE, mime)
                            put(MediaStore.Downloads.IS_PENDING, 1)
                        }
                        val resolver = contentResolver
                        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                            ?: throw IllegalStateException("MediaStore refused the file")
                        resolver.openOutputStream(uri)!!.use { it.write(bytes) }
                        values.clear()
                        values.put(MediaStore.Downloads.IS_PENDING, 0)
                        resolver.update(uri, values, null, null)
                        result.success(uri.toString())
                    } catch (e: Exception) {
                        result.error("save_failed", e.message, null)
                    }
                }
                // Podcast music (docs/podcast.md 5c): decode a bundled OGG to raw 16-bit mono PCM at `rate`, once.
                "decodeAudio" -> {
                    val src = call.argument<String>("src")!!
                    val dst = call.argument<String>("dst")!!
                    val rate = call.argument<Int>("rate") ?: 24000
                    Thread {
                        val main = Handler(Looper.getMainLooper())
                        try {
                            val n = decodeToPcm(src, dst, rate)
                            main.post { result.success(n) }
                        } catch (e: Exception) {
                            main.post { result.error("decode_failed", e.message, null) }
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
    }

    /** MediaExtractor + MediaCodec -> mono (channel average) -> linear resample to [rate] -> s16le file. */
    private fun decodeToPcm(src: String, dst: String, rate: Int): Int {
        val ex = MediaExtractor()
        ex.setDataSource(src)
        val track = (0 until ex.trackCount).first { ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)!!.startsWith("audio/") }
        ex.selectTrack(track)
        val fmt = ex.getTrackFormat(track)
        var inRate = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var channels = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        val codec = MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!)
        codec.configure(fmt, null, null, 0)
        codec.start()
        val mono = ArrayList<Short>()
        val info = MediaCodec.BufferInfo()
        var inDone = false
        var outDone = false
        while (!outDone) {
            if (!inDone) {
                val i = codec.dequeueInputBuffer(10_000)
                if (i >= 0) {
                    val buf = codec.getInputBuffer(i)!!
                    val n = ex.readSampleData(buf, 0)
                    if (n < 0) {
                        codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inDone = true
                    } else {
                        codec.queueInputBuffer(i, 0, n, ex.sampleTime, 0)
                        ex.advance()
                    }
                }
            }
            val o = codec.dequeueOutputBuffer(info, 10_000)
            if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                inRate = codec.outputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                channels = codec.outputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            } else if (o >= 0) {
                val sb = codec.getOutputBuffer(o)!!.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                val frames = sb.remaining() / channels
                for (f in 0 until frames) {
                    var sum = 0
                    for (c in 0 until channels) sum += sb.get(f * channels + c)
                    mono.add((sum / channels).toShort())
                }
                codec.releaseOutputBuffer(o, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outDone = true
            }
        }
        codec.stop()
        codec.release()
        ex.release()
        val outLen = if (inRate == rate) mono.size else (mono.size.toLong() * rate / inRate).toInt()
        BufferedOutputStream(FileOutputStream(dst)).use { os ->
            val step = inRate.toDouble() / rate
            for (i in 0 until outLen) {
                val v = if (inRate == rate) mono[i].toInt() else {
                    val x = i * step
                    val i0 = x.toInt().coerceAtMost(mono.size - 1)
                    val i1 = (i0 + 1).coerceAtMost(mono.size - 1)
                    val fr = x - i0
                    (mono[i0] * (1 - fr) + mono[i1] * fr).toInt()
                }
                os.write(v and 0xff)
                os.write((v shr 8) and 0xff)
            }
        }
        return outLen
    }
}
