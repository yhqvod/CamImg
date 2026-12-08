# CamImg release R8 keep rules
#
# 两类规则：
# 1) -dontwarn：可选类在 Android 上不存在，编译期有引用、运行期走不到。
# 2) -keep：库靠反射 / ServiceLoader / 强转来决定算法实现，混淆后会在
#    类初始化阶段炸掉——表现为「点启动接收就闪退」。
#
# 踩过的坑：release 包点「启动接收」必崩
#   java.lang.ExceptionInInitializerError
#   Caused by: java.lang.ClassCastException
#   at <MINA 的某个 <clinit>>
# MINA SSHD 用反射 + ServiceLoader 装配 SecurityProviderRegistrar / 密码
# 与签名算法实现，BouncyCastle 也是靠服务发现拿 Provider。R8 改名后
# Class.forName / Provider 查找拿到的类型对不上，强转直接抛异常。
# debug 包不开 R8，所以只有 release 崩——**这类问题必须用 release 包验收**。

# ---------------------------------------------------------------- MINA SSHD
-keep class org.apache.sshd.** { *; }
-keep interface org.apache.sshd.** { *; }
-keepclassmembers class org.apache.sshd.** { *; }
-dontwarn org.apache.sshd.**

# ServiceLoader 注册的算法 / 安全提供者实现（接口在 sshd 包里，实现可能散落）
-keep class * implements org.apache.sshd.common.util.security.SecurityProviderRegistrar { *; }
-keep class * implements org.apache.sshd.common.io.IoServiceFactoryFactory { *; }

# ------------------------------------------------------------ Bouncy Castle
-keep class org.bouncycastle.** { *; }
-dontwarn org.bouncycastle.**

# ------------------------------------------------------------------- slf4j
-keep class org.slf4j.** { *; }
-dontwarn org.slf4j.**
-dontwarn org.slf4j.impl.StaticLoggerBinder

# 反射 / 序列化需要保留的元数据（MINA 的 host key 序列化、注解扫描）
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod,Exceptions

# JMX（javax.management）不在 Android SDK 中，SSHD 的异常剥离工具会引用
-dontwarn javax.management.MBeanException
-dontwarn javax.management.ReflectionException

# Bouncy Castle 1.78 内部 ML-KEM 后量子参数类，仅在使用该套件时实例化
-dontwarn org.bouncycastle.crypto.params.MLKEMParameters

# --------------------------------------------------------------- MediaPipe
# 任务图是 JNI 里按类名反射构造的，名字被改掉会在**运行时**炸
# （UnsupportedOperationException / ClassNotFound），R8 阶段看不出来。
-keep class com.google.mediapipe.** { *; }
-keep interface com.google.mediapipe.** { *; }
-keepclassmembers class com.google.mediapipe.** { *; }

# tasks-core 的 AAR 误把 AutoValue 的**注解处理器**打进了运行时 jar
# （com.google.auto.value.processor.*、autovalue.shaded.*）。它们依赖
# javax.lang.model / javax.annotation.processing，这两个包在 Android 上
# 根本不存在。debug 不跑 R8 所以测不出来，release 会直接构建失败。
-dontwarn javax.lang.model.**
-dontwarn javax.annotation.processing.**
-dontwarn com.google.auto.value.**
-dontwarn autovalue.shaded.**
-dontwarn com.google.auto.value.extension.**

# GraphProfiler / loadBinaryGraphTemplate 的签名里引用了 protobuf 生成类
# （com.google.mediapipe.proto.*），tasks-vision 这个 artifact 并没有把它
# 打进来——那是 solutions / full 包才有的。这两个 API 我们一次都不调用，
# 只让 R8 别因为「签名里提到的类不存在」整包失败。
-dontwarn com.google.mediapipe.proto.**

# flogger 是 MediaPipe 的日志门面，`Graph.<clinit>` 里就要用它建 logger。
# 它的 backend 走 SPI 反射（PlatformProvider），R8 判定「没人调用」会把整包
# 裁掉——现象是 **类还在、初始化失败**：`ExceptionInInitializerError`，
# 之后同一个类永远变成 `NoClassDefFoundError`，三个模型全部装载失败。
-keep class com.google.common.flogger.** { *; }
-keep class com.google.flogger.** { *; }
-dontwarn com.google.common.flogger.**
-dontwarn com.google.flogger.**

# protobuf-javalite 用**反射按字段名**找字段（`typeUrl_` 这一类），
# GeneratedMessageLite 的 schema 是运行时查表的。类名或字段名被改，
# 就会抛 `Field xxx for com.google.protobuf.X not found`——
# 这行日志看起来像数据错误，其实是混淆造成的。
-keep class com.google.protobuf.** { *; }
-keepclassmembers class com.google.protobuf.** { *; }
-dontwarn com.google.protobuf.**

# 顺带保住 proto 生成类的字段名（MediaPipe 的 task graph 配置就是 proto）
-keepclassmembers class * extends com.google.protobuf.GeneratedMessageLite {
    <fields>;
}
