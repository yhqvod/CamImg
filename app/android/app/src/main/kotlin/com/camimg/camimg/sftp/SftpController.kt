package com.camimg.camimg.sftp

import java.net.Inet4Address
import java.net.NetworkInterface

/**
 * SFTP 服务器全局控制器（单例）。
 *
 * 服务器生命周期由本单例管理；前台服务（SftpForegroundService）只负责显示通知与保活。
 * 这样 Activity 可以【同步】启动服务器并立即拿到端口，不受前台服务异步启动的时序影响。
 */
object SftpController {

    private val server = SftpServer()

    @Volatile var port: Int = 2222
    @Volatile var username: String = "camimg"
    @Volatile var password: String = "camimg"
    @Volatile var incomingDir: String = ""
    @Volatile var hostKeyPath: String = ""

    val isRunning: Boolean
        get() = server.isRunning

    /** 启动服务器，返回实际监听端口。 */
    @Throws(Exception::class)
    fun start(p: Int, u: String, pw: String, dir: String, keyPath: String): Int {
        val actual = server.start(dir, keyPath, p, u, pw)
        port = actual
        username = u
        password = pw
        incomingDir = dir
        hostKeyPath = keyPath
        return actual
    }

    /** 停止服务器。 */
    fun stop() {
        server.stop()
    }

    /** 获取本机 WiFi 的 IPv4 地址（相机要连接的目标）。 */
    fun wifiIpAddress(): String {
        return try {
            NetworkInterface.getNetworkInterfaces()?.toList()
                ?.filter { it.isUp && !it.isLoopback }
                ?.flatMap { it.inetAddresses.toList() }
                ?.filterIsInstance<Inet4Address>()
                ?.firstOrNull()
                ?.hostAddress
                ?: "未连接 WiFi"
        } catch (e: Exception) {
            "未知"
        }
    }
}
