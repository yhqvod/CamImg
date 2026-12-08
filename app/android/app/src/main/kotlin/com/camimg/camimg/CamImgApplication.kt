package com.camimg.camimg

import android.app.Application
import org.apache.sshd.common.util.OsUtils
import org.bouncycastle.jce.provider.BouncyCastleProvider
import java.security.Security

/**
 * 应用入口：在 SFTP 服务器启动前完成 Android 平台所需的安全/环境初始化。
 *
 * 1. 注册 BouncyCastle provider —— Android 系统自带 JCE 在 API 33 以下缺少
 *    Ed25519 签名与 X25519 密钥交换，而现代 SFTP 客户端（含相机）默认就用
 *    这些算法，不补上会导致握手失败。
 * 2. 告知 MINA SSHD 运行在 Android，并补齐 Android 缺失的 user.home/user.dir
 *    系统属性，避免 SSHD 内部 NPE。
 */
class CamImgApplication : Application() {

    override fun onCreate() {
        super.onCreate()

        // 1. BouncyCastle provider
        Security.removeProvider("BC")
        Security.addProvider(BouncyCastleProvider())

        // 2. MINA SSHD 的 Android 适配
        OsUtils.setAndroid(true)

        val filesPath = filesDir.absolutePath
        System.setProperty("user.home", filesPath)
        System.setProperty("user.dir", filesPath)
        System.setProperty("user.name", "camimg")
    }
}
