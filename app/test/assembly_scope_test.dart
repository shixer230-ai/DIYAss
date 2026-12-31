import 'dart:convert';

import 'package:diy_helper/assembly/assembly_style.dart';
import 'package:diy_helper/assembly/studio_photos.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Photos extends StudioPhotos {
  final removed = <String>[];

  @override
  Future<void> remove(String id) async => removed.add(id);
}

const _image = '1766000000000001';
const _other = '1766000000000002';

AssemblyStyle _look(String name, [String photoId = '']) =>
    AssemblyStyle.initial().copyWith(
      nameplate: name,
      studio: photoId.isEmpty ? Studio.auto : Studio.photo,
      photoId: photoId,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('游客和不同账号可使用相同的方案编号及收藏名，切号后完成的写入归原账号', () async {
    const plan = 'local.default_1';
    const scopes = {
      'guest': '游客',
      '甲/乙': '甲',
      '甲.乙': '乙',
      '甲_乙': '丙',
      'guest.look.local': '丁',
    };
    await Future.wait([
      for (final entry in scopes.entries)
        () async {
          final store = AssemblyStyleStore(scope: entry.key);
          final look = _look(entry.value);
          await store.save(plan, look);
          await store.updateFavorite('同名', look);
        }(),
    ]);
    for (final entry in scopes.entries) {
      final store = AssemblyStyleStore(scope: entry.key);
      expect((await store.load(plan)).nameplate, entry.value);
      expect((await store.favorites())['同名']!.nameplate, entry.value);
    }
    expect((await AssemblyStyleStore().load(plan)).nameplate, '游客');
    expect((await AssemblyStyleStore(scope: '').load(plan)).nameplate, '游客');
    final fresh = AssemblyStyleStore(scope: '新账号');
    expect((await fresh.load(plan)).nameplate, isEmpty);
    expect(await fresh.favorites(), isEmpty);
  });

  test('复制、删除和清理预览只影响当前账号的指定方案', () async {
    final a = AssemblyStyleStore(scope: 'alice');
    final b = AssemblyStyleStore(scope: 'alice.2');
    await a.save('local.p', _look('本地'));
    await a.duplicate('local.p', 'preview.p');
    await a.duplicate('local.p', 'preview.old');
    await b.save('preview.old', _look('其他账号'));
    await a.saveFavorites({'收藏': _look('原收藏')});
    await b.saveFavorites({'收藏': _look('另存')});
    await a.prunePreviews('', {});
    expect((await a.load('preview.old')).nameplate, '本地');
    await a.prunePreviews('preview.', {'p'});
    expect((await a.load('preview.old')).nameplate, isEmpty);
    expect((await a.load('preview.p')).nameplate, '本地');
    expect((await a.load('local.p')).nameplate, '本地');
    expect((await b.load('preview.old')).nameplate, '其他账号');
    await a.remove('preview.old');
    await a.updateFavorite('收藏', null);
    expect(await a.favorites(), isEmpty);
    expect((await b.favorites())['收藏']!.nameplate, '另存');
    expect((await b.load('preview.old')).nameplate, '其他账号');
  });

  test('跨账号方案、副本和收藏共用照片时，最后一份引用释放后才回收', () async {
    final photos = _Photos();
    final a = AssemblyStyleStore(scope: 'a', photos: photos);
    final b = AssemblyStyleStore(scope: 'b', photos: photos);
    final guest = AssemblyStyleStore(photos: photos);
    final style = _look('照片', _image);
    await a.save('p', style);
    await a.duplicate('p', 'copy');
    await b.save('p', style);
    await a.remove('p');
    await a.remove('copy');
    expect(photos.removed, isEmpty);
    await guest.updateFavorite('照片', style);
    await b.remove('p');
    await a.releasePhotos({
      _image,
      'custom_avatar.jpg',
      '../custom_background.png',
    });
    expect(photos.removed, isEmpty);
    await guest.updateFavorite('照片', null);
    await guest.releasePhotos({_image});
    expect(photos.removed, [_image]);
  });

  test('旧版配色和收藏只保护照片，原方案、主题与登录偏好原样保留', () async {
    final original = <String, Object>{
      'build_plans': '[{"id":"default_1"}]',
      'build_plan_current_id': 'default_1',
      'build_plan_pending_delete': '["old"]',
      'theme_mode': 'dark',
      'theme_seed': 0xff246810,
      'background_blur': true,
      'nickname': '原用户',
      'donator_status_a': true,
      'assembly_look_v1_default_1': jsonEncode(_look('旧外观', _image)),
      'assembly_favorites_v1': jsonEncode({'旧收藏': _look('旧收藏', _other)}),
    };
    SharedPreferences.setMockInitialValues(original);
    final photos = _Photos();
    for (final scope in ['guest', 'a']) {
      final store = AssemblyStyleStore(scope: scope, photos: photos);
      expect((await store.load('default_1')).nameplate, isEmpty);
      expect(await store.favorites(), isEmpty);
      await store.save('default_1', _look('新的', _image));
      await store.remove('default_1');
      await store.releasePhotos({_image, _other});
    }
    expect(photos.removed, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect({for (final key in prefs.getKeys()) key: prefs.get(key)}, original);
  });
}
