package com.cyto.outstagram

import android.content.Context
import android.net.Uri
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.AudioEncoderSettings
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Podcast chapters WAV -> AAC in .m4a (docs/podcast.md P3: ~0.5 MB/min instead of ~2.8), with Media3 Transformer
 * (already in the app for video). `toAac(path, out, bitrate)` -> out path; fails with "busy" / "failed".
 * Dart keeps the WAV when this fails, so playback never depends on it.
 */
@UnstableApi
class AudioEncoder(private val context: Context, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private var running: Transformer? = null

    init {
        MethodChannel(messenger, "outstagram/audio").setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "toAac") return result.notImplemented()
        if (running != null) return result.error("busy", "Another file is being encoded", null)
        val path = call.argument<String>("path")!!
        val out = File(call.argument<String>("out")!!)
        val bitrate = call.argument<Int>("bitrate") ?: 64_000
        out.delete()
        val encoders = DefaultEncoderFactory.Builder(context)
            .setRequestedAudioEncoderSettings(AudioEncoderSettings.Builder().setBitrate(bitrate).build())
            .setEnableFallback(true)
            .build()
        val t = Transformer.Builder(context)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(encoders)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    running = null
                    result.success(out.absolutePath)
                }

                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                    running = null
                    out.delete()
                    result.error("failed", exportException.message ?: "Encoding failed", exportException.errorCodeName)
                }
            })
            .build()
        running = t
        try {
            t.start(EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(File(path)))).build(), out.absolutePath)
        } catch (e: Exception) {
            running = null
            result.error("failed", e.message ?: "Encoding failed", null)
        }
    }
}
