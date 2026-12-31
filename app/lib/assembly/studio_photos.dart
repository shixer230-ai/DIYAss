import 'dart:io';
import 'dart:ui' as ui;

import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

/// 仅操作装机背景的私有副本，不改动相册或主页背景
class StudioPhotos {
  StudioPhotos({this.directory});
  final Directory? directory;

  static bool validId(String id) => RegExp(r'^\d{15,20}$').hasMatch(id);

  Future<File> file(String id) async {
    if (!validId(id)) throw const FormatException('照片标识不正确');
    final root = directory ?? await getApplicationDocumentsDirectory();
    return File('${root.path}/assembly_photos/$id.img');
  }

  Future<String?> pick() async {
    final image = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 2160,
      maxHeight: 2160,
      imageQuality: 90,
      requestFullMetadata: false,
    );
    if (image == null) return null;
    return save(image);
  }

  Future<String> save(XFile image) async {
    if (await image.length() > 20 * 1024 * 1024) {
      throw const FormatException('请使用 20 MB 以内的照片');
    }
    final bytes = await image.readAsBytes();
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 16,
      targetHeight: 16,
    );
    try {
      final frame = await codec.getNextFrame();
      frame.image.dispose();
    } finally {
      codec.dispose();
    }
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final target = await file(id);
    await target.parent.create(recursive: true);
    await target.writeAsBytes(bytes, flush: true);
    return id;
  }

  Future<void> remove(String id) async {
    final local = await file(id);
    if (await local.exists()) await local.delete();
  }
}
