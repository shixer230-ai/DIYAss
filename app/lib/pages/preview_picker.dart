import 'package:flutter/material.dart';

import '../assembly/assembly_model.dart';
import '../data/hardware_catalog.dart' show HardwareSearchIndex;
import '../models/hardware_spec.dart';
import '../models/build_plan.dart';
import '../theme/app_theme.dart';
import '../utils/category_icons.dart';
import '../utils/copy_model.dart';

final previewCoolers = [
  for (final model in [
    '360 一体水冷',
    '240 一体水冷',
    '单塔风冷',
    '双塔风冷',
    '120 一体水冷',
    '140 一体水冷',
    '280 一体水冷',
    '420 一体水冷',
    '下压式风冷',
    '双塔三扇风冷',
    kStockCoolerModel,
    '92mm 单塔风冷',
  ])
    PlanComponent(
      category: '散热',
      brand: '',
      model: model,
      price: 0,
      platform: '',
    ),
];

class PreviewPicker extends StatefulWidget {
  const PreviewPicker({super.key, required this.part, required this.library});

  final List<HardwareSpec> library;

  final AssemblyPart part;

  @override
  State<PreviewPicker> createState() => _PreviewPickerState();
}

class _PreviewPickerState extends State<PreviewPicker> {
  late final _category = widget.part.component?.category ?? widget.part.label;
  late final _items = widget.library
      .where((spec) => spec.category == _category)
      .toList();
  late final _index = HardwareSearchIndex(_items);
  final _scroll = ScrollController();
  String _query = '';

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  List<PlanComponent> get _options => widget.part.key == 'cooler'
      ? previewCoolers
      : [
          for (final spec in _query.isEmpty ? _items : _index.search(_query))
            PlanComponent(
              category: spec.category,
              brand: spec.brand,
              model: spec.model,
              price: 0,
              platform: '',
            ),
        ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final options = _options;
    return Scaffold(
      appBar: GlassAppBar(
        title: Text(
          '选择$_category',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          children: [
            if (widget.part.key != 'cooler') ...[
              GlassField(
                child: TextField(
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: '搜索品牌、型号或规格',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                  onChanged: (value) {
                    if (_scroll.hasClients) _scroll.jumpTo(0);
                    setState(() => _query = value.trim());
                  },
                ),
              ),
              const SizedBox(height: 12),
            ],
            Flexible(
              child: options.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('没找到型号，试试更短的关键词'),
                    )
                  : GlassSurface(
                      child: ListView.separated(
                        controller: _scroll,
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        itemCount: options.length,
                        separatorBuilder: (_, _) =>
                            const Divider(indent: 56, endIndent: 16),
                        itemBuilder: (context, index) {
                          final part = options[index];
                          final current =
                              part.model == widget.part.component?.model &&
                              part.brand == widget.part.component?.brand;
                          return ListTile(
                            leading: Icon(
                              categoryIcon(_category),
                              color: theme.colorScheme.primary,
                            ),
                            title: Text(
                              formatCopyModelText(
                                part.model,
                                brand: part.brand,
                              ),
                              style: theme.textTheme.bodyLarge,
                            ),
                            trailing: current
                                ? Icon(
                                    Icons.check_rounded,
                                    color: theme.colorScheme.primary,
                                  )
                                : null,
                            onTap: () => Navigator.of(context)
                                .pop(current ? widget.part.component : part),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
