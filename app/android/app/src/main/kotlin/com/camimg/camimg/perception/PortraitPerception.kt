package com.camimg.camimg.perception

import android.content.Context
import android.graphics.Bitmap
import android.util.Log
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.framework.image.ByteBufferExtractor
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.facelandmarker.FaceLandmarker
import com.google.mediapipe.tasks.vision.imagesegmenter.ImageSegmenter
import com.google.mediapipe.tasks.vision.poselandmarker.PoseLandmarker
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 人像感知：一套模型解决「东西在哪」。
 *
 * 为什么重构掉原来的手写算法：人像修饰 227 个功能点里，78% 的难点是
 * **定位**（眼角在哪、发际线在哪、裆线在哪），只有 22% 是渲染。原来用
 * `FaceDetector` + 轮廓泛洪硬凑，每加一个功能就要重写一遍启发式，而且
 * 换一张照片就失效。接一次关键点，后面两百个功能都只是「拿这些点算
 * 一个位移」。
 *
 * 三个模型（都在 assets/models/，Apache-2.0，可商用）：
 * - `face_landmarker.task`      478 点 + 52 个表情系数（3.6 MB）
 * - `pose_landmarker_lite.task` 33 个身体点 + 33 个可见度（5.5 MB）
 * - `selfie_multiclass.tflite`  6 类逐像素分割（15.6 MB）
 *
 * 与参考产品的结构性差异：像素蛋糕是相机预览（33 ms/帧，模型必须极轻），
 * 这里是后期编辑（一张图跑一次），所以用 lite 而非 heavy 也不会卡，
 * 反而省内存。
 */
class PortraitPerception(private val context: Context) {

    companion object {
        const val CHANNEL = "com.camimg.camimg/perception"
        private const val TAG = "CamImgPerc"

        /** 身体 33 点的索引（与 MediaPipe BlazePose 一致），Dart 侧也用这套。 */
        private const val POSE_POINT_FLOATS = 4 // x, y, z, visibility

        /** 模型推理边长 256。注意 MediaPipe 的 categoryMask 会**上采样回输入
         *  尺寸**，实测 640 输入回 464×640、1280 输入回 853×1280；
         *  所以「分割输入多大」直接决定传给 Dart 的类别图有多细。 */
        private const val SEG_SIZE = 256
    }

    private var faceLandmarker: FaceLandmarker? = null
    private var poseLandmarker: PoseLandmarker? = null
    private var segmenter: ImageSegmenter? = null

    /**
     * 单线程推理池。
     *
     * 三个模型加起来常驻两三百 MB，同时跑两条推理会直接把中低端机顶到
     * OOM；串行还有额外好处——后一次检测总是读到前一次的结果，不会出现
     * 「连点两次重新识别，画面用旧点、状态行显示新点」。
     */
    private val worker = Executors.newSingleThreadExecutor { r ->
        Thread(r, "camimg-perception").apply { priority = Thread.NORM_PRIORITY - 1 }
    }
    private val busy = AtomicBoolean(false)

    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        return when (call.method) {
            "detect" -> {
                val width = call.argument<Int>("width") ?: 0
                val height = call.argument<Int>("height") ?: 0
                val rgba = call.argument<ByteArray>("rgba")
                // 第二步（分割精度）：人脸点继续用 640 图，分割单独收一张
                // 长边 1280 的图。模型仍输出 256，但下采样前的细节多一倍，
                // 发丝、下颌线这类细边界不会再被 640→256 一步抹平。
                // 老调用方不传这几个参数，自动退回原来的共用图路径。
                val segRgba = call.argument<ByteArray>("segRgba")
                val segW = call.argument<Int>("segW") ?: 0
                val segH = call.argument<Int>("segH") ?: 0
                if (width <= 0 || height <= 0 || rgba == null) {
                    result.error("INVALID", "rgba/width/height 缺失", null)
                } else if (!busy.compareAndSet(false, true)) {
                    // 上一帧还没跑完。直接拒绝，让 Dart 侧知道「在忙」而不是
                    // 默默排队——排队会让用户看到一串过期的结果依次闪过。
                    result.error("BUSY", "上一次检测未完成", null)
                } else {
                    worker.execute {
                        val out = try {
                            detect(rgba, width, height, segRgba, segW, segH)
                        } catch (e: Throwable) {
                            Log.d(TAG, "detect failed: " + brief(e))
                            null
                        } finally {
                            busy.set(false)
                        }
                        // 必须回主线程：MethodChannel 的 Result 只能在创建它的
                        // 线程上调用，后台线程直接 reply 会抛
                        // "Reply already submitted" 或干脆静默丢弃。
                        post { if (out == null) result.success(null) else result.success(out) }
                    }
                }
                true
            }

            // 离开编辑页时释放。三个模型常驻 ~300 MB，不释放的话连开几张
            // 照片就会被系统回收掉整个 Activity。
            "release" -> {
                worker.execute {
                    runCatching { faceLandmarker?.close() }
                    runCatching { poseLandmarker?.close() }
                    runCatching { segmenter?.close() }
                    faceLandmarker = null
                    poseLandmarker = null
                    segmenter = null
                    Log.d(TAG, "released")
                    post { result.success(true) }
                }
                true
            }

            else -> false
        }
    }

    /// 一条能定位问题的错误串。
    ///
    /// 只打 `e.message` 是不够的：MediaPipe 抛的异常经常 message 为 null
    /// （比如 `NullPointerException`）或只有一个类名前缀，看日志等于没看。
    /// 这里补上类名与调用栈头三行，一眼能看出是「模型没读到」还是
    /// 「native 库没加载」。
    private fun brief(e: Throwable): String {
        val head = e.stackTrace.take(3).joinToString(" <- ") { "${it.className}:${it.lineNumber}" }
        return "${e.javaClass.simpleName}(${e.message}) @ $head"
    }

    private fun post(block: () -> Unit) {
        android.os.Handler(android.os.Looper.getMainLooper()).post(block)
    }

    /** Activity 销毁时直接释放，不走通道（那时 Dart 侧可能已经拆掉引擎）。 */
    fun releaseAll() {
        runCatching { faceLandmarker?.close() }
        runCatching { poseLandmarker?.close() }
        runCatching { segmenter?.close() }
        faceLandmarker = null
        poseLandmarker = null
        segmenter = null
        worker.shutdown()
        Log.d(TAG, "released (destroy)")
    }

    // —— 模型装载 ——

    private fun face(): FaceLandmarker {
        faceLandmarker?.let { return it }
        val base = BaseOptions.builder()
            .setModelAssetPath("models/face_landmarker.task")
            .build()
        val options = FaceLandmarker.FaceLandmarkerOptions.builder()
            .setBaseOptions(base)
            .setRunningMode(RunningMode.IMAGE)
            // 合影最多认 4 张，取最大那张当主角——与人像面板的「主体」
            // 语义一致。再多就是浪费，用户也不会去选第 7 个人的脸。
            .setNumFaces(4)
            .setOutputFaceBlendshapes(true)
            .build()
        return FaceLandmarker.createFromOptions(context, options).also {
            faceLandmarker = it
            Log.d(TAG, "face landmarker ready")
        }
    }

    private fun pose(): PoseLandmarker {
        poseLandmarker?.let { return it }
        val base = BaseOptions.builder()
            .setModelAssetPath("models/pose_landmarker_lite.task")
            .build()
        val options = PoseLandmarker.PoseLandmarkerOptions.builder()
            .setBaseOptions(base)
            .setRunningMode(RunningMode.IMAGE)
            .setNumPoses(1)
            // 不需要分割掩码：同一个信息 selfie_multiclass 给得更细，
            // 少一条输出就少一份显存与一次后处理。
            .setOutputSegmentationMasks(false)
            .build()
        return PoseLandmarker.createFromOptions(context, options).also {
            poseLandmarker = it
            Log.d(TAG, "pose landmarker ready")
        }
    }

    private fun seg(): ImageSegmenter {
        segmenter?.let { return it }
        val base = BaseOptions.builder()
            .setModelAssetPath("models/selfie_multiclass_256x256.tflite")
            .build()
        val options = ImageSegmenter.ImageSegmenterOptions.builder()
            .setBaseOptions(base)
            .setRunningMode(RunningMode.IMAGE)
            .setOutputCategoryMask(true)
            .setOutputConfidenceMasks(false)
            .build()
        return ImageSegmenter.createFromOptions(context, options).also {
            segmenter = it
            Log.d(TAG, "segmenter ready")
        }
    }

    // —— 主流程 ——

    private fun detect(
        rgba: ByteArray,
        width: Int,
        height: Int,
        segRgba: ByteArray?,
        segW: Int,
        segH: Int,
    ): Map<String, Any> {
        val started = System.currentTimeMillis()
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        // Dart 侧打包的是 RGBA8888，与 Android 的 ARGB_8888 内存字节序一致
        // （小端 → R,G,B,A），直接整块拷贝，不逐像素换位。
        bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(rgba))
        val image = BitmapImageBuilder(bitmap).build()

        val out = HashMap<String, Any>(8)

        // 1) 人脸：任何一步失败都只影响自己，不能让整张图检测报废。
        try {
            val r = face().detect(image)
            val faces = r.faceLandmarks()
            if (faces.isNotEmpty()) {
                // 取点数最多的那张。MediaPipe 已按置信度排序，但侧面照有时
                // 会先返回一张只认出半张脸的，点数少一半，位置也偏。
                val main = faces.maxByOrNull { it.size }!!
                val n = main.size
                val xy = DoubleArray(n * 2)
                val z = DoubleArray(n)
                var minX = 1.0; var minY = 1.0; var maxX = 0.0; var maxY = 0.0
                for (i in 0 until n) {
                    val p = main[i]
                    xy[i * 2] = p.x().toDouble()
                    xy[i * 2 + 1] = p.y().toDouble()
                    z[i] = p.z().toDouble()
                    if (p.x() < minX) minX = p.x().toDouble()
                    if (p.y() < minY) minY = p.y().toDouble()
                    if (p.x() > maxX) maxX = p.x().toDouble()
                    if (p.y() > maxY) maxY = p.y().toDouble()
                }
                out["face"] = xy
                out["faceZ"] = z
                out["faceBox"] = doubleArrayOf(minX, minY, maxX, maxY)
                out["faceCount"] = faces.size

                // 52 个表情系数：闭眼/微笑/张嘴/鼓腮。牙齿美化要知道嘴张没张，
                // 亮眼要知道眼睛闭没闭——这些都不能靠几何硬推。
                val blend = r.faceBlendshapes().orElse(null)
                if (blend != null && blend.isNotEmpty()) {
                    val scores = blend[0]
                    val arr = DoubleArray(scores.size)
                    for (i in scores.indices) arr[i] = scores[i].score().toDouble()
                    out["blends"] = arr
                }
            }
        } catch (e: Throwable) {
            Log.d(TAG, "face failed: " + brief(e))
        }

        // 2) 身体 33 点：肩、髋、膝、踝都能直接读，不用再从宽度剖面猜。
        try {
            val r = pose().detect(image)
            val poses = r.landmarks()
            if (poses.isNotEmpty()) {
                val pts = poses[0]
                val arr = DoubleArray(pts.size * POSE_POINT_FLOATS)
                for (i in pts.indices) {
                    val p = pts[i]
                    arr[i * POSE_POINT_FLOATS] = p.x().toDouble()
                    arr[i * POSE_POINT_FLOATS + 1] = p.y().toDouble()
                    arr[i * POSE_POINT_FLOATS + 2] = p.z().toDouble()
                    arr[i * POSE_POINT_FLOATS + 3] = p.visibility().orElse(0f).toDouble()
                }
                out["pose"] = arr
            }
        } catch (e: Throwable) {
            Log.d(TAG, "pose failed: " + brief(e))
        }

        // 3) 逐像素 6 类分割：0 背景 / 1 头发 / 2 身体皮肤 / 3 面部皮肤
        //    / 4 衣服 / 5 其他（眼镜、饰品）。磨皮要避开衣服纹理，
        //    美白不能连背景一起提亮，这些都要靠它。
        var segBitmap: Bitmap? = null
        try {
            // 只换分割的输入，不动人脸/身体的 640 图：478 点本来就是
            // 裁脸后放大推理的，给它更大的图只是多花内存。
            val hi = segRgba != null && segW > 0 && segH > 0 &&
                segRgba.size >= segW * segH * 4
            val segImage = if (hi) {
                val bmp = Bitmap.createBitmap(segW, segH, Bitmap.Config.ARGB_8888)
                segBitmap = bmp
                bmp.copyPixelsFromBuffer(ByteBuffer.wrap(segRgba))
                BitmapImageBuilder(bmp).build()
            } else {
                image
            }
            Log.d(TAG, "seg input ${segImage.width}x${segImage.height}")
            val r = seg().segment(segImage)
            val mask = r.categoryMask().orElse(null)
            if (mask != null) {
                // MPImage 没有 getByteBuffer()：0.10.x 把取像素统一收进了
                // ByteBufferExtractor（内部会按容器类型选 bitmap / buffer /
                // MediaImage 三条路，自己写一份早晚会漏掉某一种）。
                val buf = ByteBufferExtractor.extract(mask)
                buf.rewind()
                val bytes = ByteArray(buf.remaining())
                buf.get(bytes)
                out["seg"] = bytes
                out["segW"] = mask.width
                out["segH"] = mask.height
            }
        } catch (e: Throwable) {
            Log.d(TAG, "seg failed: " + brief(e))
        } finally {
            segBitmap?.recycle()
        }

        bitmap.recycle()
        Log.d(
            TAG,
            "detect ${width}x${height} in ${System.currentTimeMillis() - started}ms " +
                "face=${(out["face"] as? DoubleArray)?.size?.div(2) ?: 0} " +
                "pose=${(out["pose"] as? DoubleArray)?.size?.div(POSE_POINT_FLOATS) ?: 0} " +
                "seg=${(out["seg"] as? ByteArray)?.size ?: 0}"
        )
        return out
    }
}
