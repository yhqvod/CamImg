/// 显影引擎的 worker isolate。
///
/// 为什么必须隔离：`spk_open` / `spk_render` 都是同步阻塞的 C 调用，一帧
/// `preview` 在真机上几十毫秒、`full` 可以到秒级。直接在主 isolate 上调会
/// 让整个界面停摆——滑杆手感直接消失。
///
/// 约定：
/// * 引擎实例与所有会话都**只存在于 worker 里**，主 isolate 只拿像素与数字；
/// * 命令串行执行，保证结果顺序与请求顺序一致；
/// * 每次渲染带自增 `gen`，积压的旧请求在 worker 侧就直接丢掉，不白烧一次
///   GPU 提交；主 isolate 收到过期帧也会丢弃。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'film_params.dart';
import 'spektra_engine.dart';

/// 引擎启动后拿到的静态信息。
class FilmEngineInfo {
  FilmEngineInfo(this.capabilities, this.schema);

  final String capabilities;
  final List<FilmParamField> schema;
}

class _SpawnData {
  _SpawnData(this.replyTo, this.resourcesDir);
  final SendPort replyTo;
  final String resourcesDir;
}

/// 主 isolate 侧的句柄。
class FilmWorker {
  FilmWorker._(this._isolate, this._toWorker, this._from);

  final Isolate _isolate;
  final SendPort _toWorker;
  final ReceivePort _from;

  final Map<int, Completer<Map<String, Object?>>> _pending = {};
  int _seq = 0;

  static Future<FilmWorker> start() async {
    // 资源解包必须在主 isolate 做：worker 里没有 asset bundle 的二进制通道。
    final resourcesDir = await prepareResources();
    final from = ReceivePort();
    final ready = Completer<SendPort>();
    late final FilmWorker worker;
    from.listen((message) {
      if (message is SendPort) {
        ready.complete(message);
        return;
      }
      if (message is Map) worker._onMessage(message.cast<String, Object?>());
    });
    final isolate = await Isolate.spawn(
      _entry,
      _SpawnData(from.sendPort, resourcesDir),
      debugName: 'film-worker',
    );
    final sendPort = await ready.future;
    worker = FilmWorker._(isolate, sendPort, from);
    return worker;
  }

  void _onMessage(Map<String, Object?> message) {
    final id = message['id'];
    if (id is! int) return;
    _pending.remove(id)?.complete(message);
  }

  Future<Map<String, Object?>> _call(
    String op, [
    Map<String, Object?> payload = const {},
  ]) {
    final id = ++_seq;
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = completer;
    _toWorker.send({'id': id, 'op': op, ...payload});
    return completer.future;
  }

  /// 打开引擎并读 schema + capabilities。
  Future<FilmEngineInfo> init() async {
    final reply = await _call('init');
    _throwIfFailed(reply, 'init');
    return FilmEngineInfo(
      '${reply['capabilities'] ?? ''}',
      parseSchema('${reply['schema'] ?? '{}'}'),
    );
  }

  /// 打开一帧。像素是主 isolate 已经解码好的 8 位 sRGB RGBA。
  Future<void> open({
    required Uint8List rgba,
    required int width,
    required int height,
    required Map<String, Object?> params,
  }) async {
    final reply = await _call('open', {
      'rgba': TransferableTypedData.fromList([rgba]),
      'width': width,
      'height': height,
      'params': jsonEncode(params),
    });
    _throwIfFailed(reply, 'open');
  }

  /// 下发参数。返回引擎的应答 JSON（`{"invalidated": [...], "params": {...}}`）
  /// ——诊断时靠它分辨"参数没送到"还是"送到了但画面本该不变"：应答里没有
  /// 某个 key，就说明引擎根本没认这个名字。
  Future<String> setParams(Map<String, Object?> delta) async {
    final reply = await _call('set', {'params': jsonEncode(delta)});
    _throwIfFailed(reply, 'set_params');
    return '${reply['reply'] ?? reply['result'] ?? ''}';
  }

  /// 片门在画布上的归一化位置（引擎原样 JSON），诊断"落在画面里还是片边"用。
  Future<String> overscanGeometry() async {
    final reply = await _call('geometry');
    _throwIfFailed(reply, 'overscan_geometry');
    return '${reply['geometry'] ?? '{"valid":false}'}';
  }

  /// 渲染一档。返回 null 表示这一帧被更新的请求顶掉了。
  Future<RenderedPixels?> render(String tier, int gen) async {
    final reply = await _call('render', {'tier': tier, 'gen': gen});
    _throwIfFailed(reply, 'render');
    if (reply['stale'] == true) return null;
    final data = reply['pixels'];
    if (data is! TransferableTypedData) return null;
    return RenderedPixels(
      data.materialize().asUint8List(),
      reply['width'] as int? ?? 0,
      reply['height'] as int? ?? 0,
      reply['ms'] as int? ?? 0,
    );
  }

  /// 把「缩略图源」交给 worker 缓存：长边已缩到 [width]/[height]，之后每支
  /// 胶片只用一句 `thumb` 就能取一张小样。
  ///
  /// 为什么源要缓存在 worker：25 支胶片就是 25 次渲染，每次重传一份 RGBA
  /// （512 长边约 0.7 MB）纯属白搬；`TransferableTypedData` 转移过一次之后
  /// 原 buffer 也不能再用。缓存一次，后面只传参数。
  Future<void> prepareThumbSource({
    required Uint8List rgba,
    required int width,
    required int height,
  }) async {
    final reply = await _call('thumb_source', {
      'rgba': TransferableTypedData.fromList([rgba]),
      'width': width,
      'height': height,
    });
    _throwIfFailed(reply, 'thumb_source');
  }

  /// 渲一张胶片小样。每次开一个**临时会话**，渲完立刻释放。
  ///
  /// 不能复用主会话：主会话里是用户正在调的那支胶片与他的全部参数，拿它去
  /// 渲另外二十几支就得每张渲完再恢复一遍主预览（等于每张烧两次主渲染）。
  /// 引擎自身维护 `sessions` 列表、`capabilities` 里 `concurrent: true`，
  /// 多一个会话是它设计内的用法——但**必须 release**，否则 25 个会话常驻，
  /// 真机会直接 OOM。
  Future<RenderedPixels?> thumb(
    Map<String, Object?> params, {
    String tier = 'live',
  }) async {
    final reply = await _call('thumb', {
      'params': jsonEncode(params),
      'tier': tier,
    });
    _throwIfFailed(reply, 'thumb');
    final data = reply['pixels'];
    if (data is! TransferableTypedData) return null;
    return RenderedPixels(
      data.materialize().asUint8List(),
      reply['width'] as int? ?? 0,
      reply['height'] as int? ?? 0,
      reply['ms'] as int? ?? 0,
    );
  }

  Future<void> close() async {
    await _call('close');
  }

  Future<void> dispose() async {
    try {
      await _call('dispose').timeout(const Duration(seconds: 5));
    } catch (_) {
      // worker 已经不在了，也要把 isolate 收掉。
    }
    _from.close();
    _isolate.kill(priority: Isolate.immediate);
    // isolate 已杀，还在等的 Completer 永远收不到回包；必须显式失败，
    // 否则 dispose 期间并发的调用方会永久挂起。
    for (final pending in _pending.values) {
      if (!pending.isCompleted) {
        pending.completeError(StateError('FilmWorker 已关闭'));
      }
    }
    _pending.clear();
  }

  void _throwIfFailed(Map<String, Object?> reply, String what) {
    if (reply['ok'] == true) return;
    throw StateError('$what 失败：${reply['error'] ?? '未知错误'}');
  }
}

void _entry(_SpawnData data) {
  final inbox = ReceivePort();
  data.replyTo.send(inbox.sendPort);

  SpektraEngine? engine;
  FilmSession? session;
  // 缩略图源（长边已缩）：缓存一次，25 支胶片共用。
  Uint8List? thumbRgba;
  var thumbWidth = 0;
  var thumbHeight = 0;
  // 最新收到并开始渲染的 gen：比它小的请求直接丢，不浪费一次 GPU 提交。
  var newest = 0;

  void reply(int? id, Map<String, Object?> body) {
    data.replyTo.send({'id': id, ...body});
  }

  inbox.listen((message) async {
    if (message is! Map) return;
    final id = message['id'] as int?;
    final op = '${message['op']}';
    try {
      switch (op) {
        case 'init':
          engine = await SpektraEngine.instance(resourcesDir: data.resourcesDir);
          reply(id, {
            'ok': true,
            'capabilities': engine!.capabilities,
            'schema': engine!.paramsSchema,
          });
        case 'open':
          final transferable = message['rgba'];
          final rgba = transferable is TransferableTypedData
              ? transferable.materialize().asUint8List()
              : Uint8List(0);
          session?.dispose();
          newest = 0;
          session = engine!.open(
            rgba,
            message['width'] as int,
            message['height'] as int,
            params: (jsonDecode('${message['params']}') as Map)
                .cast<String, Object?>(),
          );
          reply(id, {'ok': true});
        case 'set':
          final ack = session?.setParams(
            (jsonDecode('${message['params']}') as Map).cast<String, Object?>(),
          );
          reply(id, {'ok': true, 'reply': ack ?? ''});
        case 'geometry':
          final s0 = session;
          if (s0 == null) {
            reply(id, {'ok': false, 'error': '会话已关闭'});
            return;
          }
          reply(id, {'ok': true, 'geometry': s0.overscanGeometryJson()});
        case 'render':
          final s = session;
          if (s == null) {
            reply(id, {'ok': false, 'error': '会话已关闭'});
            return;
          }
          final gen = message['gen'] as int? ?? 0;
          if (gen < newest) {
            reply(id, {'ok': true, 'stale': true});
            return;
          }
          newest = gen;
          final watch = Stopwatch()..start();
          final frame = await s.renderPixels('${message['tier']}');
          reply(id, {
            'ok': true,
            'stale': gen < newest,
            'pixels': TransferableTypedData.fromList([frame.pixels]),
            'width': frame.width,
            'height': frame.height,
            'ms': watch.elapsedMilliseconds,
          });
        case 'thumb_source':
          final source = message['rgba'];
          thumbRgba = source is TransferableTypedData
              ? source.materialize().asUint8List()
              : Uint8List(0);
          thumbWidth = message['width'] as int? ?? 0;
          thumbHeight = message['height'] as int? ?? 0;
          reply(id, {'ok': true});
        case 'thumb':
          final cached = thumbRgba;
          if (cached == null || thumbWidth <= 0 || thumbHeight <= 0) {
            reply(id, {'ok': false, 'error': '缩略图源还没准备好'});
            return;
          }
          // 每次一支胶片：临时会话 + live 档，渲完立刻释放（见 thumb() 注释）。
          final watchThumb = Stopwatch()..start();
          final one = engine!.open(
            cached,
            thumbWidth,
            thumbHeight,
            params: (jsonDecode('${message['params']}') as Map)
                .cast<String, Object?>(),
          );
          try {
            final thumbFrame = await one.renderPixels(
              '${message['tier'] ?? 'live'}',
            );
            reply(id, {
              'ok': true,
              'pixels': TransferableTypedData.fromList([thumbFrame.pixels]),
              'width': thumbFrame.width,
              'height': thumbFrame.height,
              'ms': watchThumb.elapsedMilliseconds,
            });
          } finally {
            one.dispose();
          }
        case 'close':
          session?.dispose();
          session = null;
          reply(id, {'ok': true});
        case 'dispose':
          session?.dispose();
          session = null;
          engine?.dispose();
          engine = null;
          thumbRgba = null;
          thumbWidth = thumbHeight = 0;
          reply(id, {'ok': true});
        default:
          reply(id, {'ok': false, 'error': '未知操作 $op'});
      }
    } catch (e) {
      reply(id, {'ok': false, 'error': '$e'});
    }
  });
}
