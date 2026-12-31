import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'assembly_style.dart';

/// 调色过程中只预览，松手后合并为一次撤销和一次本机写入
class StyleController extends ChangeNotifier {
  StyleController(this.planId, {AssemblyStyleStore? store, int? caseFans})
    : _store = store ?? AssemblyStyleStore(),
      _caseFans = caseFans,
      _value = caseFans == null
          ? AssemblyStyle.initial()
          : AssemblyStyle.forCase(caseFans);

  final String planId;
  final AssemblyStyleStore _store;
  AssemblyStyle _value;
  int? _caseFans;
  AssemblyStyle get value => _value;

  AssemblyStyle _forCase(AssemblyStyle style) {
    final count = _caseFans;
    if (!style.followCaseFans || count == null || count == style.fanCount) {
      return style;
    }
    return style.copyWith(fanCount: count, followCaseFans: true);
  }

  void setCaseFans(int count) {
    _caseFans = count;
    _value = _forCase(_value);
  }

  Map<String, AssemblyStyle> _favorites = {};
  Map<String, AssemblyStyle> get favorites => Map.unmodifiable(_favorites);
  final _undo = <AssemblyStyle>[];
  final _redo = <AssemblyStyle>[];
  final _releasedPhotos = <String>{};
  AssemblyStyle? _beforeDrag;
  bool get previewing => _beforeDrag != null;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  bool ready = false;
  bool _disposed = false;
  String? error;
  Future<void> _writes = Future.value();
  Future<void> get saved => _writes;

  Future<void> load() async {
    try {
      final style = await _store.load(planId, initial: _value);
      final saved = await _store.favorites();
      if (_disposed) return;
      _value = _forCase(style);
      _favorites = saved;
    } catch (_) {
      error = '未能读取本机配色';
    }
    if (_disposed) return;
    ready = true;
    notifyListeners();
  }

  void _enqueue(Future<void> Function() write, String message) {
    _writes = _writes.then((_) async {
      try {
        await write();
      } catch (_) {
        if (!_disposed) {
          error = message;
          notifyListeners();
        }
      }
    });
  }

  void _save() {
    final next = _value;
    _enqueue(() => _store.save(planId, next), '配色未能保存到本机');
    notifyListeners();
  }

  void preview(AssemblyStyle next) {
    if (!ready) return;
    _beforeDrag ??= _value;
    _value = _forCase(next);
    notifyListeners();
  }

  void commit(AssemblyStyle next) {
    if (!ready) return;
    final previous = _forCase(_beforeDrag ?? value);
    next = _forCase(next);
    if (previous.photoId != next.photoId) {
      _releasedPhotos.addAll(
        [previous.photoId, next.photoId]..removeWhere((id) => id.isEmpty),
      );
    }
    _beforeDrag = null;
    _value = next;
    if (jsonEncode(previous) == jsonEncode(next)) {
      notifyListeners();
      return;
    }
    _undo.add(previous);
    if (_undo.length > 60) _undo.removeAt(0);
    _redo.clear();
    _save();
  }

  void finishDrag() {
    if (_beforeDrag != null) commit(_value);
  }

  void undo() {
    finishDrag();
    if (!canUndo) return;
    _redo.add(_value);
    _value = _forCase(_undo.removeLast());
    _save();
  }

  void redo() {
    if (!canRedo) return;
    _undo.add(_value);
    _value = _forCase(_redo.removeLast());
    _save();
  }

  void favorite(String name) {
    final oldPhoto = _favorites[name]?.photoId;
    if (oldPhoto != null && oldPhoto.isNotEmpty && oldPhoto != _value.photoId) {
      _releasedPhotos.add(oldPhoto);
    }
    _favorites = {..._favorites, name: value};
    _saveFavorite(name);
  }

  void removeFavorite(String name) {
    final id = _favorites[name]?.photoId;
    if (id != null && id.isNotEmpty) _releasedPhotos.add(id);
    _favorites = {..._favorites}..remove(name);
    _saveFavorite(name);
  }

  void _saveFavorite(String name) {
    final current = _favorites;
    _enqueue(() async {
      try {
        final stored = await _store.updateFavorite(name, current[name]);
        if (!_disposed && identical(_favorites, current)) {
          _favorites = stored;
          notifyListeners();
        }
      } catch (_) {
        final stored = await _store.favorites();
        if (!_disposed && identical(_favorites, current)) _favorites = stored;
        rethrow;
      }
    }, '收藏未能保存到本机');
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_beforeDrag != null) {
      final next = _value;
      _enqueue(() => _store.save(planId, next), '');
    }
    if (_releasedPhotos.isNotEmpty) {
      _enqueue(() => _store.releasePhotos(_releasedPhotos), '');
    }
    super.dispose();
  }
}
