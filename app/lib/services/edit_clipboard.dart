import '../adjust/edit_doc.dart';

/// 「复制设置 / 粘贴设置」的进程内剪贴板。
///
/// 编辑页复制、照片库多选批量粘贴，都通过这里传递完整的编辑状态。
class EditClipboard {
  EditClipboard._();
  static final instance = EditClipboard._();

  EditDoc? _doc;
  String? _source;
  int _copiedAt = 0;

  bool get hasData => _doc != null;
  String? get source => _source;
  int get copiedAt => _copiedAt;
  EditDoc? get doc => _doc;

  void copy(EditDoc doc, String sourceName) {
    _doc = doc;
    _source = sourceName;
    _copiedAt = DateTime.now().millisecondsSinceEpoch;
  }

  void clear() {
    _doc = null;
    _source = null;
    _copiedAt = 0;
  }
}
