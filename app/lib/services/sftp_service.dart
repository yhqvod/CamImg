import 'package:flutter/services.dart';

/// SFTP 服务器桥接服务：通过 MethodChannel 调用 Android 原生层的 MINA SSHD 服务器。
class SftpService {
  static const MethodChannel _channel = MethodChannel('com.camimg.camimg/sftp');

  /// 启动 SFTP 服务器，返回连接信息（ip / port / username / password / incomingDir）。
  Future<Map<String, dynamic>> start({
    int port = 2222,
    String username = 'camimg',
    String password = 'camimg',
  }) async {
    final result = await _channel.invokeMethod<dynamic>('start', {
      'port': port,
      'username': username,
      'password': password,
    });
    return Map<String, dynamic>.from(result as Map);
  }

  /// 停止 SFTP 服务器。
  Future<void> stop() async {
    await _channel.invokeMethod('stop');
  }

  /// 查询服务器是否在运行。
  Future<bool> isRunning() async {
    return await _channel.invokeMethod<bool>('isRunning') ?? false;
  }

  /// 查询运行状态与连接信息（ip / port / username / password / running）。
  ///
  /// 接收页不再是常驻 tab，离开再进来时靠它恢复「已启动」和连接卡片。
  Future<Map<String, dynamic>> status() async {
    final result = await _channel.invokeMethod<dynamic>('status');
    return Map<String, dynamic>.from(result as Map? ?? const {});
  }

  /// 获取接收目录路径（相机推图落盘的位置）。
  Future<String?> getIncomingDir() async {
    return await _channel.invokeMethod<String>('getIncomingDir');
  }

  /// 请求通知权限（Android 13+ 前台服务通知需要）。
  Future<void> requestNotificationPermission() async {
    await _channel.invokeMethod('requestNotificationPermission');
  }
}
