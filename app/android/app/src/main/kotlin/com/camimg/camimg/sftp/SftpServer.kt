package com.camimg.camimg.sftp

import org.apache.sshd.common.file.virtualfs.VirtualFileSystemFactory
import org.apache.sshd.server.SshServer
import org.apache.sshd.server.auth.password.PasswordAuthenticator
import org.apache.sshd.server.keyprovider.SimpleGeneratorHostKeyProvider
import org.apache.sshd.server.session.ServerSession
import org.apache.sshd.sftp.server.SftpSubsystemFactory
import java.nio.file.Paths

/**
 * 内置 SFTP 服务器（Apache MINA SSHD 封装）。
 *
 * 职责：让相机通过 WiFi 主动把选中的 RAW/JPEG 推送到手机。
 * - 密码认证（用户名/密码由 App 提供，展示给用户在相机端填写）
 * - SFTP 子系统（v3，与相机兼容）
 * - 文件根目录映射到 App 内部存储的接收目录，相机可在其下建子目录
 */
class SftpServer {

    @Volatile
    private var sshd: SshServer? = null

    val isRunning: Boolean
        get() = sshd?.isStarted == true

    /**
     * 启动 SFTP 服务器。
     *
     * @param rootDir 文件接收根目录（相机上传的文件会落到这里）
     * @param hostKeyPath Host key 文件路径（应放在接收目录之外，避免被当成照片）
     * @param port 监听端口（Android 非 root 只能绑 >1024，默认 2222）
     * @param username 登录用户名
     * @param password 登录密码
     * @return 实际监听端口
     */
    @Throws(Exception::class)
    fun start(rootDir: String, hostKeyPath: String, port: Int, username: String, password: String): Int {
        if (isRunning) return sshd!!.port

        val server = SshServer.setUpDefaultServer()
        server.port = port

        // Host key：首次启动自动生成并持久化，之后复用（保证客户端指纹稳定）
        server.keyPairProvider = SimpleGeneratorHostKeyProvider(Paths.get(hostKeyPath))

        // 密码认证
        server.passwordAuthenticator = object : PasswordAuthenticator {
            override fun authenticate(u: String, p: String, session: ServerSession): Boolean =
                u == username && p == password
        }

        // SFTP 子系统（不含 shell，相机只能用 SFTP 传文件）
        server.subsystemFactories = listOf(SftpSubsystemFactory())

        // 文件系统：把 SFTP 根目录限定到接收目录
        server.fileSystemFactory = VirtualFileSystemFactory(Paths.get(rootDir))

        server.start()
        sshd = server
        return server.port
    }

    /** 停止服务器。 */
    fun stop() {
        sshd?.let { s ->
            try {
                s.stop(true)
            } catch (_: Exception) {
                // 忽略关闭时的异常
            }
        }
        sshd = null
    }
}
