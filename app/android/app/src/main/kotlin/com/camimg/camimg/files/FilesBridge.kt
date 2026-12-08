package com.camimg.camimg.files

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.util.Log
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer

/**
 * 预设文件导入 / 导出桥接。
 *
 * 用系统文件选择器（SAF）读取或写入文件，不需要额外存储权限，
 * 也不需要引入第三方 Flutter 插件。
 *
 * 这一版顺带承担两件「零依赖」的事：
 * 1. **从手机相册导入照片**：系统相册多选 → 复制进 app 私有目录，
 *    补上「照片只能靠相机推送进来」这个缺口；
 * 2. **系统分享**：把成品写进缓存目录，用 FileProvider 换成 content://
 *    再交给系统分享面板，微信 / 朋友圈 / 隔空投送都能直接收到。
 */
class FilesBridge(private val activity: Activity) {

    companion object {
        const val CHANNEL = "com.camimg.camimg/files"
        const val REQ_PICK = 9101
        const val REQ_SAVE = 9102
        const val REQ_IMPORT = 9103

        /// 相册导入只收这些扩展名：与 `RawPreview.extensions` + 照片库扫描
        /// 保持一致，免得「导进来了但照片库扫不到」。
        ///
        /// **别把 heic 加进这个集合**——Flutter 的解码器（Skia）不认 HEIF，
        /// 文件进来之后 `Image.file` / `instantiateImageCodec` 全部抛异常，
        /// 照片库会变成一片打不开的空白。HEIC 走下面的 [TRANSCODE_EXT]：
        /// 导入时先用系统解码器转成 JPEG 落盘，下游就当普通 JPG 用。
        private val PHOTO_EXT = setOf(
            "jpg", "jpeg", "png",
            "arw", "cr2", "cr3", "nef", "dng", "raf", "orf", "rw2",
        )

        /// 需要**转码**才能进项目库的格式：系统能解，Flutter 不能。
        ///
        /// 与 [PHOTO_EXT] 必须不相交——同一个扩展名走两条路径会互相打架。
        /// 转码结果一律改成 `.jpg`，所以 Dart 侧的白名单不需要知道 heic 的
        /// 存在（`import_formats_test` 那条「两侧逐项相等」的断言照旧成立）。
        private val TRANSCODE_EXT = setOf("heic", "heif")

        /// 转码质量。HEIC 本来就是高效率有损压缩，再压一次必然掉一点点，
        /// 95 是「看不出差别」和「文件别翻倍」之间的常用折中。
        private const val TRANSCODE_QUALITY = 95

        /// HEIF 只有 Android 9（API 28）起才进得了 `ImageDecoder` /
        /// `ExifInterface`。API 26/27 的机器上解不了，只能明确告诉用户。
        private const val HEIF_MIN_SDK = 28

        private const val TAG = "CamImgFiles"

        /// HEIC 转码后要搬到 JPEG 上的拍摄参数。
        ///
        /// 只挑「项目真的会读」的那些（见 `lib/raw/exif_reader.dart`）：
        /// 相框模板靠 Make/Model 自动选、编辑页显示拍摄参数、导出时原样带走。
        /// 不整段复制——HEIC 里的缩略图、MakerNote、深度图都是按原始容器
        /// 尺寸写的，搬到 JPEG 里就是一堆对不上的偏移。
        ///
        /// `TAG_ISO_SPEED_RATINGS` 必须用**大写**这个常量：小写的
        /// `TAG_ISO_SPEED` 写的是别的 tag，读了等于没读。
        private val COPY_EXIF = listOf(
            ExifInterface.TAG_MAKE,
            ExifInterface.TAG_MODEL,
            // 平台的 ExifInterface 没有 TAG_LENS_MODEL 这个常量，只能写名字。
            // 读不到就返回 null、跳过，不影响图片本身。
            "LensModel",
            ExifInterface.TAG_DATETIME_ORIGINAL,
            ExifInterface.TAG_DATETIME,
            ExifInterface.TAG_SOFTWARE,
            ExifInterface.TAG_ARTIST,
            ExifInterface.TAG_COPYRIGHT,
            ExifInterface.TAG_EXPOSURE_TIME,
            ExifInterface.TAG_F_NUMBER,
            ExifInterface.TAG_FOCAL_LENGTH,
            ExifInterface.TAG_FOCAL_LENGTH_IN_35MM_FILM,
            ExifInterface.TAG_EXPOSURE_BIAS_VALUE,
            ExifInterface.TAG_ISO_SPEED_RATINGS,
            ExifInterface.TAG_FLASH,
            ExifInterface.TAG_WHITE_BALANCE,
        )
    }

    private var pendingPick: MethodChannel.Result? = null
    private var pendingSave: MethodChannel.Result? = null
    private var pendingSaveBytes: ByteArray? = null
    private var pendingImport: MethodChannel.Result? = null
    private var pendingImportDir: String? = null

    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        return when (call.method) {
            "pickFile" -> {
                if (pendingPick != null) {
                    result.error("BUSY", "已有文件选择请求", null)
                    return true
                }
                pendingPick = result
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                }
                try {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQ_PICK)
                } catch (e: Exception) {
                    pendingPick = null
                    result.error("NO_PICKER", e.message, null)
                }
                true
            }

            "saveFile" -> {
                val name = call.argument<String>("name") ?: "preset.camimg"
                val bytes = call.argument<ByteArray>("bytes")
                if (bytes == null) {
                    result.error("INVALID", "bytes 为空", null)
                    return true
                }
                if (pendingSave != null) {
                    result.error("BUSY", "已有保存请求", null)
                    return true
                }
                pendingSave = result
                pendingSaveBytes = bytes
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "application/octet-stream"
                    putExtra(Intent.EXTRA_TITLE, name)
                    addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                    addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                }
                try {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQ_SAVE)
                } catch (e: Exception) {
                    pendingSave = null
                    pendingSaveBytes = null
                    result.error("NO_PICKER", e.message, null)
                }
                true
            }

            // —— 从系统相册导入照片 ——
            "importPhotos" -> {
                if (pendingImport != null) {
                    result.error("BUSY", "已有导入请求", null)
                    return true
                }
                val dir = call.argument<String>("dir")
                if (dir.isNullOrEmpty()) {
                    result.error("INVALID", "缺少目标目录", null)
                    return true
                }
                pendingImport = result
                pendingImportDir = dir
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "image/*"
                    // 多选：相机一次拍的一组片子要能一把捞进来。
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                }
                try {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQ_IMPORT)
                } catch (e: Exception) {
                    pendingImport = null
                    pendingImportDir = null
                    result.error("NO_PICKER", e.message, null)
                }
                true
            }

            // —— 系统分享面板 ——
            "shareFile" -> {
                val path = call.argument<String>("path")
                val mime = call.argument<String>("mime") ?: "image/jpeg"
                if (path.isNullOrEmpty()) {
                    result.error("INVALID", "path 为空", null)
                    return true
                }
                try {
                    val f = File(path)
                    if (!f.exists() || f.length() == 0L) {
                        result.error("NOT_FOUND", "文件不存在或为空", null)
                        return true
                    }
                    // 私有目录里的文件不能直接给外面用，必须换成 content://
                    // （API 24+ 传 file:// 会抛 FileUriExposedException）。
                    val uri = FileProvider.getUriForFile(
                        activity,
                        activity.packageName + ".files",
                        f
                    )
                    val send = Intent(Intent.ACTION_SEND).apply {
                        type = mime
                        putExtra(Intent.EXTRA_STREAM, uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    val chooser = Intent.createChooser(send, "分享照片").apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    activity.startActivity(chooser)
                    result.success(true)
                } catch (e: Exception) {
                    result.error("SHARE_FAILED", e.message, null)
                }
                true
            }

            // —— 分享用的临时目录（缓存内，调一次清一次）——
            "shareCacheDir" -> {
                val dir = File(activity.cacheDir, "share").apply { mkdirs() }
                dir.listFiles()?.forEach { it.delete() }
                result.success(dir.absolutePath)
                true
            }

            else -> false
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        when (requestCode) {
            REQ_PICK -> {
                val result = pendingPick ?: return false
                pendingPick = null
                if (resultCode != Activity.RESULT_OK || data?.data == null) {
                    result.success(null)
                    return true
                }
                try {
                    val uri: Uri = data.data!!
                    val bytes = activity.contentResolver.openInputStream(uri)
                        ?.use { it.readBytes() }
                    if (bytes == null) {
                        result.error("READ_FAILED", "无法读取所选文件", null)
                    } else {
                        result.success(
                            mapOf(
                                "name" to displayName(uri),
                                "bytes" to bytes
                            )
                        )
                    }
                } catch (e: Exception) {
                    result.error("READ_FAILED", e.message, null)
                }
                return true
            }

            REQ_SAVE -> {
                val result = pendingSave ?: return false
                val bytes = pendingSaveBytes
                pendingSave = null
                pendingSaveBytes = null
                if (resultCode != Activity.RESULT_OK || data?.data == null || bytes == null) {
                    result.success(false)
                    return true
                }
                try {
                    activity.contentResolver.openOutputStream(data.data!!)
                        ?.use { it.write(bytes) }
                        ?: throw Exception("无法打开输出流")
                    result.success(true)
                } catch (e: Exception) {
                    result.error("WRITE_FAILED", e.message, null)
                }
                return true
            }

            REQ_IMPORT -> {
                val result = pendingImport ?: return false
                val dirPath = pendingImportDir
                pendingImport = null
                pendingImportDir = null
                if (resultCode != Activity.RESULT_OK || data == null || dirPath.isNullOrEmpty()) {
                    result.success(null)
                    return true
                }
                try {
                    val uris = mutableListOf<Uri>()
                    val clip = data.clipData
                    if (clip != null) {
                        for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri)
                    } else {
                        data.data?.let { uris.add(it) }
                    }
                    val target = File(dirPath).apply { mkdirs() }
                    val imported = mutableListOf<Map<String, Any>>()
                    val skipped = mutableListOf<String>()
                    // 系统版本太低解不了 HEIC 时，单独报出去，别让用户看到
                    // 「都不是相机格式」——那句话会把人指到完全错的方向。
                    var heifBlocked = 0
                    for (uri in uris) {
                        val name = displayName(uri)
                        val ext = name.substringAfterLast('.', "").lowercase()
                        val transcode = TRANSCODE_EXT.contains(ext)
                        if (!PHOTO_EXT.contains(ext) && !transcode) {
                            skipped.add(name)
                            continue
                        }
                        // 转码的产物一定是 .jpg：下游（照片库扫描、解码、导出）
                        // 只认这个扩展名，改完之后整条链路都不用知道 heic 存在。
                        val out = if (transcode) {
                            val stem = name.substringBeforeLast('.', name)
                            uniqueFile(target, "$stem.jpg")
                        } else {
                            uniqueFile(target, name)
                        }
                        try {
                            if (transcode) {
                                if (Build.VERSION.SDK_INT < HEIF_MIN_SDK) {
                                    heifBlocked++
                                    throw Exception("系统版本不支持 HEIC 解码")
                                }
                                if (!transcodeToJpeg(uri, out)) {
                                    throw Exception("HEIC 解码失败")
                                }
                            } else {
                                activity.contentResolver.openInputStream(uri)?.use { input ->
                                    out.outputStream().use { output ->
                                        input.copyTo(output, 64 * 1024)
                                    }
                                } ?: throw Exception("无法读取所选文件")
                            }
                            // 有的相册返回的是 0 字节的占位（云端未下载），
                            // 这种要当失败报出去，别在照片库里留一个打不开的条目。
                            if (out.length() == 0L) throw Exception("空文件")
                            imported.add(
                                mapOf("name" to out.name, "path" to out.absolutePath)
                            )
                        } catch (e: Exception) {
                            out.delete()
                            skipped.add(name)
                        }
                    }
                    result.success(
                        mapOf(
                            "imported" to imported,
                            "skipped" to skipped,
                            "heifBlocked" to heifBlocked,
                        )
                    )
                } catch (e: Exception) {
                    result.error("IMPORT_FAILED", e.message, null)
                }
                return true
            }

            else -> return false
        }
    }

    /**
     * 把 HEIC/HEIF 解出来、转正、编码成 JPEG 存到 [out]。
     *
     * 为什么是「导入时转码」而不是「保留原文件、读的时候再解」：
     *
     * 1. Flutter 的解码器不认 HEIF。全项目有十几处直接
     *    `Image.file` / `instantiateImageCodec`（网格、大图、编辑、相框、
     *    胶片），逐个改成本地解码桥，等于给每个读图点都套一层异步 + 缓存，
     *    缩略图列表那种一屏几十张的会直接卡死。
     * 2. 转成 JPEG 之后，照片库扫描、编辑、导出、XMP 全部走原来那条路，
     *    不新增任何分支——少一条分支就少一处「预览对、导出错」。
     *
     * 代价是**多一次有损编码**（HEIC → 位图 → JPEG q95）。HEIC 本身已经
     * 是有损压缩，再压一次会有极轻微损失，换来的是整条链路通。要无损就
     * 只能走方案 1，那条路的复杂度和性能代价都不划算。
     *
     * 三个必须做对的细节：
     * - **软件位图**：`ImageDecoder` 在 API 28+ 可能返回 hardware bitmap，
     *   而对它调 `compress()` 会抛 IllegalArgumentException。必须显式
     *   `ALLOCATOR_SOFTWARE`。
     * - **方向别转两次**：HEIF 有两个地方能表达「正着看」——容器里的
     *   `irot`/`imir` 属性，和 EXIF 的 Orientation 标签。`ImageDecoder`
     *   只认前者，而 iPhone 系 HEIC 往往两个都写（且一致）。实测一张
     *   `irot=3` + `Orientation=6` 的样张，解出来已经是 1271×921，
     *   再按 EXIF 转一次就转回竖的了——所以要先看容器有没有 irot/imir，
     *   有就一律不碰像素。
     * - **搬拍摄参数**：相框模板靠 EXIF Make 自动选，丢了这个功能就瞎了。
     *
     * @return 成功写出非空文件才算 true。
     */
    private fun transcodeToJpeg(uri: Uri, out: File): Boolean {
        val t0 = System.currentTimeMillis()
        val resolver = activity.contentResolver
        var orientation = ExifInterface.ORIENTATION_NORMAL
        var source: ExifInterface? = null
        try {
            resolver.openInputStream(uri)?.use { input ->
                source = ExifInterface(input)
                orientation = source?.getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL,
                ) ?: ExifInterface.ORIENTATION_NORMAL
            }
        } catch (e: Exception) {
            // 读不到 EXIF 不该让整张图进不来：方向按「本来就是正的」处理。
            Log.w(TAG, "HEIC EXIF 读取失败：${e.message}")
        }

        val decoded = try {
            decodeHeic(resolver, uri, sample = 1)
        } catch (e: OutOfMemoryError) {
            // 4800 万像素的 HEIC 解成 ARGB_8888 要 190 MB，再转一次正就翻倍。
            // 这种图宁可降一半尺寸也不能直接丢掉（用户不理解为什么这张进不来）。
            Log.w(TAG, "HEIC 解码内存不足，降一半尺寸重试")
            try {
                decodeHeic(resolver, uri, sample = 2)
            } catch (e2: OutOfMemoryError) {
                Log.w(TAG, "HEIC 降采样后仍内存不足")
                return false
            }
        } catch (e: Exception) {
            Log.w(TAG, "HEIC 解码失败：${e.message}")
            return false
        }

        // 容器自己带 irot/imir 的话，ImageDecoder 已经转过了，不能再按
        // EXIF 转第二次（转两次等于没转，方向回到原点）。
        val containerTurned = hasContainerTransform(uri)
        val upright =
            if (containerTurned) decoded else applyOrientation(decoded, orientation)
        Log.i(
            TAG,
            "HEIC ${out.name} orientation=$orientation container=$containerTurned " +
                "${decoded.width}x${decoded.height} -> " +
                "${upright.width}x${upright.height} " +
                "${System.currentTimeMillis() - t0}ms",
        )
        if (upright !== decoded) decoded.recycle()

        val ok = try {
            out.outputStream().use { stream ->
                upright.compress(Bitmap.CompressFormat.JPEG, TRANSCODE_QUALITY, stream)
            }
        } catch (e: Exception) {
            Log.w(TAG, "HEIC 编码失败：${e.message}")
            false
        } finally {
            upright.recycle()
        }
        if (!ok || out.length() == 0L) return false

        // 像素已经转正，所以把拍摄参数搬过去、Orientation 归一为 1。
        //
        // `saveAttributes()` 会把整个文件重写一遍，历史上不同 ROM 上出过把
        // JPEG 写坏的事。所以先留一份原字节，写完验一下还是不是合法 JPEG，
        // 不对就退回去——EXIF 少了顶多是相框不自动选模板，图坏了就是真丢失。
        val backup = try {
            out.readBytes()
        } catch (e: Exception) {
            null
        }
        try {
            val dst = ExifInterface(out.absolutePath)
            val src = source
            if (src != null) {
                for (tag in COPY_EXIF) {
                    val v = src.getAttribute(tag) ?: continue
                    dst.setAttribute(tag, v)
                }
            }
            dst.setAttribute(ExifInterface.TAG_ORIENTATION, "1")
            dst.saveAttributes()
            if (backup != null && !looksLikeJpeg(out)) {
                out.writeBytes(backup)
                Log.w(TAG, "HEIC 写 EXIF 后 JPEG 结构不合法，已回退")
            }
        } catch (e: Exception) {
            if (backup != null) {
                runCatching { out.writeBytes(backup) }
            }
            Log.w(TAG, "HEIC 转码后写 EXIF 失败：${e.message}")
        }
        return true
    }

    /// 只看首尾标记：`FF D8` 开头、`FF D9` 结尾就是一张完整的 JPEG。
    /// `saveAttributes()` 写坏时最典型的症状就是尾部 EOI 丢了。
    private fun looksLikeJpeg(file: File): Boolean {
        if (file.length() < 4) return false
        return try {
            java.io.RandomAccessFile(file, "r").use { raf ->
                raf.seek(0)
                val head0 = raf.read()
                val head1 = raf.read()
                raf.seek(file.length() - 2)
                val tail0 = raf.read()
                val tail1 = raf.read()
                head0 == 0xFF && head1 == 0xD8 && tail0 == 0xFF && tail1 == 0xD9
            }
        } catch (e: Exception) {
            false
        }
    }

    /// 解一张 HEIC。`sample` > 1 时按整数倍降采样（只在内存不够时用）。
    ///
    /// `ALLOCATOR_SOFTWARE` 不能省：API 28+ 的 `ImageDecoder` 可能返回
    /// hardware bitmap，对那种位图调 `compress()` 会抛 IllegalArgumentException，
    /// 症状是「所有 HEIC 都导入失败」，而且没有别的线索。
    private fun decodeHeic(
        resolver: android.content.ContentResolver,
        uri: Uri,
        sample: Int,
    ): Bitmap {
        val src = ImageDecoder.createSource(resolver, uri)
        return ImageDecoder.decodeBitmap(src) { decoder, _, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            if (sample > 1) decoder.setTargetSampleSize(sample)
        }
    }

    /// 这个 HEIF 的容器里有没有 `irot` / `imir`（旋转 / 镜像）属性。
    ///
    /// 不是全文乱搜 4 个字母——那样 mdat 里的压缩数据很容易撞上。按
    /// ISOBMFF 的盒子结构走：顶层找 `meta`，进去只能沿着
    /// `meta → iprp → ipco` 这几层往下（它们才有子盒子），命中就返回。
    /// 只读文件头 64 KB：`meta` 一定在 `mdat` 之前，不会漏。
    private fun hasContainerTransform(uri: Uri): Boolean {
        return try {
            activity.contentResolver.openInputStream(uri)?.use { input ->
                val head = ByteArray(64 * 1024)
                var n = 0
                while (n < head.size) {
                    val r = input.read(head, n, head.size - n)
                    if (r <= 0) break
                    n += r
                }
                walkIsoBoxes(head, 0, n, 0)
            } ?: false
        } catch (e: Exception) {
            Log.w(TAG, "读 HEIC 容器结构失败，按没有 irot 处理：${e.message}")
            false
        }
    }

    /// 在 [[start], [end]) 之间逐个盒子走，[depth] 限制递归层数防坏文件死循环。
    private fun walkIsoBoxes(buf: ByteArray, start: Int, end: Int, depth: Int): Boolean {
        var p = start
        while (p + 8 <= end) {
            val size = readInt(buf, p)
            val type = String(buf, p + 4, 4, Charsets.US_ASCII)
            // `irot` 后面那 1 字节是 reserved(6) + angle(2)，angle 以 90°
            // 为单位**逆时针**。很多编码器（包括 sips）对正着的图也写一个
            // irot=0，那种等于没转，不能当成「已经处理过方向」。
            if (type == "irot") {
                if (p + 9 <= end && (buf[p + 8].toInt() and 0x03) != 0) return true
            } else if (type == "imir") {
                return true
            }
            var boxSize = when {
                size == 0 -> end - p // 延伸到末尾
                size == 1 -> {
                    if (p + 16 > end) return false
                    val hi = readInt(buf, p + 8).toLong() and 0xFFFFFFFFL
                    val lo = readInt(buf, p + 12).toLong() and 0xFFFFFFFFL
                    ((hi shl 32) or lo).toInt()
                }
                else -> size
            }
            if (boxSize < 8 || p + boxSize > end) return false
            // 只有 `meta` 是 FullBox（多 4 字节版本+flags）；`iprp` 在
            // ISO 23008-12 里是普通 Box，`ipco` 也是。给 iprp 多减 4 字节
            // 会让整棵子树错位，`irot` 就永远找不到。
            val childStart = if (type == "meta") p + 12 else p + 8
            if (depth < 4 && childStart < p + boxSize) {
                val container = type == "meta" || type == "iprp" || type == "ipco"
                if (container && walkIsoBoxes(buf, childStart, p + boxSize, depth + 1)) {
                    return true
                }
            }
            p += boxSize
        }
        return false
    }

    private fun readInt(b: ByteArray, at: Int): Int =
        ((b[at].toInt() and 0xFF) shl 24) or
            ((b[at + 1].toInt() and 0xFF) shl 16) or
            ((b[at + 2].toInt() and 0xFF) shl 8) or
            (b[at + 3].toInt() and 0xFF)

    /// 按 EXIF Orientation 真的旋转/镜像像素。1 原样返回。
    private fun applyOrientation(bitmap: Bitmap, orientation: Int): Bitmap {
        val m = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> m.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> m.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> m.setScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                m.setRotate(90f)
                m.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> m.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                m.setRotate(270f)
                m.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> m.setRotate(270f)
            else -> return bitmap
        }
        return try {
            val rotated = Bitmap.createBitmap(
                bitmap, 0, 0, bitmap.width, bitmap.height, m, true,
            )
            if (rotated === bitmap) bitmap else rotated
        } catch (e: OutOfMemoryError) {
            Log.w(TAG, "HEIC 转正时内存不足，保留未转正的方向")
            bitmap
        }
    }

    /**
     * 在 [dir] 里给 [name] 找一个不冲突的文件名。
     *
     * 相册里同名照片很常见（一堆 IMG_0001.jpg）。直接覆盖会让用户以为
     * 「导入之后少了一张」，所以冲突时按 `名字-1.jpg`、`名字-2.jpg` 递增。
     */
    private fun uniqueFile(dir: File, name: String): File {
        val candidate = File(dir, name)
        if (!candidate.exists()) return candidate
        val dot = name.lastIndexOf('.')
        val stem = if (dot > 0) name.substring(0, dot) else name
        val ext = if (dot > 0) name.substring(dot) else ""
        var i = 1
        while (true) {
            val f = File(dir, "$stem-$i$ext")
            if (!f.exists()) return f
            i++
        }
    }

    private fun displayName(uri: Uri): String {
        var name = "preset"
        try {
            activity.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0 && cursor.moveToFirst()) {
                    name = cursor.getString(index) ?: name
                }
            }
        } catch (_: Exception) {
        }
        return name
    }
}
