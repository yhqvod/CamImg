package com.camimg.camimg

import android.Manifest
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.MediaStore
import com.camimg.camimg.files.FilesBridge
import com.camimg.camimg.perception.PortraitPerception
import com.camimg.camimg.sftp.SftpController
import com.camimg.camimg.sftp.SftpForegroundService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {

    private val sftpChannelName = "com.camimg.camimg/sftp"
    private val galleryChannelName = "com.camimg.camimg/gallery"

    private lateinit var filesBridge: FilesBridge

    /// 人像感知（MediaPipe）。首次检测时才装载模型，不用编辑功能就不会占内存。
    private var perception: PortraitPerception? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // SFTP 服务器桥接
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, sftpChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> startServer(call, result)
                    "stop" -> stopServer(result)
                    "isRunning" -> result.success(SftpController.isRunning)
                    // 重新进入接收页时恢复连接信息；start 不幂等，不能靠再调一次拿状态。
                    "status" -> result.success(mapOf(
                        "running" to SftpController.isRunning,
                        "ip" to SftpController.wifiIpAddress(),
                        "port" to SftpController.port,
                        "username" to SftpController.username,
                        "password" to SftpController.password
                    ))
                    "getIncomingDir" -> {
                        val dir = File(filesDir, "incoming").apply { mkdirs() }
                        result.success(dir.absolutePath)
                    }
                    "requestNotificationPermission" -> requestNotificationPermission(result)
                    else -> result.notImplemented()
                }
            }

        // 相册保存桥接
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, galleryChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveToGallery" -> saveToGallery(call, result)
                    // 分享：写到 cache/share/ 并返回路径，不往相册里存第二份。
                    "saveToCache" -> saveToCache(call, result)
                    else -> result.notImplemented()
                }
            }

        // 预设文件导入 / 导出桥接（系统文件选择器）
        filesBridge = FilesBridge(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FilesBridge.CHANNEL)
            .setMethodCallHandler { call, result ->
                if (!filesBridge.handle(call, result)) result.notImplemented()
            }

        // 人像感知：人脸 478 点 / 身体 33 点 / 6 类分割
        val perc = PortraitPerception(this)
        perception = perc
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PortraitPerception.CHANNEL)
            .setMethodCallHandler { call, result ->
                if (!perc.handle(call, result)) result.notImplemented()
            }
    }

    override fun onDestroy() {
        // 三个模型常驻内存（合计数百 MB），退出时必须放掉，否则系统会先杀
        // 进程再谈体验。直接调 releaseAll 而不走通道：此刻 Dart 侧可能已经
        // 拆掉引擎，reply 没人接。
        perception?.releaseAll()
        perception = null
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (::filesBridge.isInitialized) {
            filesBridge.onActivityResult(requestCode, resultCode, data)
        }
    }

    private fun startServer(call: MethodCall, result: MethodChannel.Result) {
        val port = call.argument<Int>("port") ?: 2222
        val username = call.argument<String>("username") ?: "camimg"
        val password = call.argument<String>("password") ?: "camimg"

        val dir = File(filesDir, "incoming").apply { mkdirs() }
        val hostKeyPath = File(filesDir, "hostkey.ser").absolutePath

        try {
            // 同步启动服务器（立即拿到端口）
            val actualPort =
                SftpController.start(port, username, password, dir.absolutePath, hostKeyPath)

            // 启动前台服务：保活 + 常驻通知
            val intent = Intent(this, SftpForegroundService::class.java)
                .setAction(SftpForegroundService.ACTION_START)
            startForegroundService(intent)

            result.success(
                mapOf(
                    "port" to actualPort,
                    "ip" to SftpController.wifiIpAddress(),
                    "username" to username,
                    "password" to password,
                    "incomingDir" to dir.absolutePath,
                )
            )
        } catch (e: Exception) {
            result.error("START_FAILED", e.message, null)
        }
    }

    private fun stopServer(result: MethodChannel.Result) {
        SftpController.stop()
        // 通知前台服务停止并移除通知
        val intent = Intent(this, SftpForegroundService::class.java)
            .setAction(SftpForegroundService.ACTION_STOP)
        startService(intent)
        result.success(true)
    }

    /** 请求通知权限（Android 13+ 需要，否则前台服务通知不显示）。 */
    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= 33) {
            val granted = checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
            if (!granted) {
                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 100)
            }
        }
        result.success(true)
    }

    /** 保存图片到系统相册（MediaStore，Pictures/CamImg）。 */
    private fun saveToGallery(call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes")
        val exifApp1 = call.argument<ByteArray>("exif")
        val iccProfile = call.argument<ByteArray>("icc")
        val format = call.argument<String>("format") ?: "jpeg"
        val quality = (call.argument<Int>("quality") ?: 92).coerceIn(1, 100)
        val jpeg = format == "jpeg"
        // TIFF 在 Dart 侧已经写好文件本体（含 EXIF），原生层只负责落盘。
        val tiff = format == "tiff"
        val fileName = call.argument<String>("fileName")
            ?: "camimg_${System.currentTimeMillis()}.${if (jpeg) "jpg" else if (tiff) "tif" else "png"}"
        if (bytes == null) {
            result.error("INVALID", "bytes 为空", null)
            return
        }
        try {
            // Flutter 侧渲染出的是 PNG；存 JPEG 时在原生层解码并重新压缩。
            val output = if (jpeg) {
                encodeJpeg(bytes, quality, exifApp1, iccProfile)
            } else {
                bytes
            }
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                put(
                    MediaStore.Images.Media.MIME_TYPE,
                    when {
                        jpeg -> "image/jpeg"
                        tiff -> "image/tiff"
                        else -> "image/png"
                    }
                )
                if (Build.VERSION.SDK_INT >= 29) {
                    put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/CamImg")
                }
            }
            val uri = contentResolver.insert(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values
            )
            if (uri == null) {
                result.error("SAVE_FAILED", "无法创建相册条目", null)
                return
            }
            contentResolver.openOutputStream(uri)?.use { it.write(output) }
                ?: throw Exception("无法打开输出流")
            result.success(true)
        } catch (e: Exception) {
            result.error("SAVE_FAILED", e.message, null)
        }
    }

    /**
     * PNG 字节 → JPEG 字节（可顺带拼 EXIF / ICC）。
     *
     * 抽出来的原因：相册落盘与「分享到缓存」两处都要走同一套压缩逻辑，
     * 分开写的话早晚会出现「存进相册的带拍摄信息、分享出去的没有」。
     */
    private fun encodeJpeg(
        bytes: ByteArray,
        quality: Int,
        exifApp1: ByteArray?,
        iccProfile: ByteArray?
    ): ByteArray {
        val bitmap = android.graphics.BitmapFactory.decodeByteArray(
            bytes, 0, bytes.size
        ) ?: throw Exception("无法解码待导出的图片")
        val stream = java.io.ByteArrayOutputStream()
        // compress 返回 false 时 stream 是空的，以前忽略返回值，结果
        // 会往相册写一个 0 字节文件。质量 100 走的是编码器里最吃内存
        // 的那条分支，低端机 OOM 时正好返回 false——宁可在应用里报错，
        // 也别让用户在相册里发现一张打不开的图。
        val encodedOk = bitmap.compress(
            android.graphics.Bitmap.CompressFormat.JPEG, quality, stream
        )
        bitmap.recycle()
        if (!encodedOk || stream.size() == 0) {
            throw Exception("JPEG 编码失败（质量 $quality）")
        }
        var compressed = stream.toByteArray()
        // Flutter 侧已经把 EXIF 组装成完整的 APP1 段，这里只负责拼接。
        if (exifApp1 != null && exifApp1.size > 4) {
            compressed = spliceExif(compressed, exifApp1)
        }
        // ICC 同理：像素值在 Flutter 侧已经按目标色域改写过，
        // 这里只补一个 APP2，声明「这些数值属于哪个色彩空间」。
        if (iccProfile != null && iccProfile.size > 0) {
            compressed = spliceIcc(compressed, iccProfile)
        }
        return compressed
    }

    /**
     * 编码后写到缓存目录，返回绝对路径——给「系统分享」用。
     *
     * 不走 MediaStore：分享是「发出去就完了」，不该在用户相册里再留一份。
     * 目录每次分享前由 `shareCacheDir` 清空，不会越积越多。
     */
    private fun saveToCache(call: MethodCall, result: MethodChannel.Result) {
        val bytes = call.argument<ByteArray>("bytes")
        val exifApp1 = call.argument<ByteArray>("exif")
        val iccProfile = call.argument<ByteArray>("icc")
        val format = call.argument<String>("format") ?: "jpeg"
        val quality = (call.argument<Int>("quality") ?: 100).coerceIn(1, 100)
        val fileName = call.argument<String>("fileName") ?: "share.jpg"
        if (bytes == null) {
            result.error("INVALID", "bytes 为空", null)
            return
        }
        try {
            val output = if (format == "jpeg") {
                encodeJpeg(bytes, quality, exifApp1, iccProfile)
            } else {
                bytes
            }
            val dir = File(cacheDir, "share").apply { mkdirs() }
            val out = File(dir, fileName)
            out.writeBytes(output)
            result.success(out.absolutePath)
        } catch (e: Exception) {
            result.error("SAVE_FAILED", e.message, null)
        }
    }

    /**
     *
     * 段格式：FFE2 | 长度 | "ICC_PROFILE\0" | 序号 | 总数 | profile 字节。
     * 我们的 profile 只有几 KB，一段就够；分块规则（每段最多 65519 字节）
     * 仍按规范实现，以后换大 profile 不会立刻出错。
     *
     * 会先剔掉已有的 ICC 段：同一张图出现两份 profile，不同软件会读到
     * 不同的色彩空间，表现随机——和 EXIF 重复是同一类坑。
     */
    private fun spliceIcc(jpeg: ByteArray, icc: ByteArray): ByteArray {
        if (jpeg.size < 4 ||
            jpeg[0] != 0xFF.toByte() || jpeg[1] != 0xD8.toByte()
        ) {
            return jpeg
        }
        val out = java.io.ByteArrayOutputStream(jpeg.size + icc.size + 64)
        out.write(0xFF)
        out.write(0xD8)

        val chunkSize = 65519
        val total = (icc.size + chunkSize - 1) / chunkSize
        for (i in 0 until total) {
            val from = i * chunkSize
            val to = minOf(from + chunkSize, icc.size)
            val body = java.io.ByteArrayOutputStream()
            body.write("ICC_PROFILE".toByteArray(Charsets.US_ASCII))
            body.write(0)
            body.write(i + 1)
            body.write(total)
            body.write(icc, from, to - from)
            val data = body.toByteArray()
            out.write(0xFF)
            out.write(0xE2)
            val len = data.size + 2
            out.write((len shr 8) and 0xFF)
            out.write(len and 0xFF)
            out.write(data)
        }

        var p = 2
        while (p + 4 <= jpeg.size) {
            if (jpeg[p] != 0xFF.toByte()) break
            val marker = jpeg[p + 1].toInt() and 0xFF
            val len = ((jpeg[p + 2].toInt() and 0xFF) shl 8) or
                (jpeg[p + 3].toInt() and 0xFF)
            if (len < 2) break
            if (marker == 0xDA) {
                // 到这里是图像数据本体，整段复制。
                out.write(jpeg, p, jpeg.size - p)
                return out.toByteArray()
            }
            val isIcc = marker == 0xE2 && len >= 16 && isIccHeader(jpeg, p + 4)
            if (!isIcc) out.write(jpeg, p, len + 2)
            p += len + 2
        }
        if (p < jpeg.size) out.write(jpeg, p, jpeg.size - p)
        return out.toByteArray()
    }

    /** 判断某个 APP2 段的负载是不是 "ICC_PROFILE\0"。 */
    private fun isIccHeader(jpeg: ByteArray, at: Int): Boolean {
        val sig = "ICC_PROFILE"
        if (at + sig.length > jpeg.size) return false
        for (i in sig.indices) {
            if (jpeg[at + i] != sig[i].code.toByte()) return false
        }
        return true
    }

    /**
     * 把 EXIF 的 APP1 段拼到 JPEG 的 SOI 之后。
     *
     * 编码器输出里可能已经带了 APP1（例如对已经导过的文件再导一次），
     * 所以原有的一律剔掉，避免同一张图出现两段 EXIF——那样不同看图软件
     * 会读到不同的值，表现随机。
     */
    private fun spliceExif(jpeg: ByteArray, app1: ByteArray): ByteArray {
        if (jpeg.size < 4 ||
            jpeg[0] != 0xFF.toByte() || jpeg[1] != 0xD8.toByte()
        ) {
            return jpeg
        }
        val out = java.io.ByteArrayOutputStream(jpeg.size + app1.size)
        out.write(0xFF)
        out.write(0xD8)
        out.write(app1)
        var p = 2
        while (p + 4 <= jpeg.size) {
            if (jpeg[p] != 0xFF.toByte()) break
            val marker = jpeg[p + 1].toInt() and 0xFF
            if (marker == 0xDA || marker == 0xD9) break // SOS / EOI，后面是图像数据
            var segLen = 0
            if (marker != 0x01 && (marker < 0xD0 || marker > 0xD7)) {
                segLen = ((jpeg[p + 2].toInt() and 0xFF) shl 8) or
                    (jpeg[p + 3].toInt() and 0xFF)
                if (segLen < 2 || p + 2 + segLen > jpeg.size) break
            }
            val isExif = marker == 0xE1 && p + 10 <= jpeg.size &&
                jpeg[p + 4] == 'E'.code.toByte() &&
                jpeg[p + 5] == 'x'.code.toByte() &&
                jpeg[p + 6] == 'i'.code.toByte() &&
                jpeg[p + 7] == 'f'.code.toByte() &&
                jpeg[p + 8] == 0.toByte() &&
                jpeg[p + 9] == 0.toByte()
            if (!isExif) out.write(jpeg, p, 2 + segLen)
            p += 2 + segLen
        }
        out.write(jpeg, p, jpeg.size - p)
        return out.toByteArray()
    }
}
