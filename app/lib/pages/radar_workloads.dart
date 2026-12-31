import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../analysis/custom_comparison.dart';
import '../analysis/workload_evidence.dart';
import '../analysis/workload_references.dart';
import '../analysis/workload_report.dart';
import '../models/custom_item.dart';
import '../theme/app_theme.dart';

class RadarWorkloads extends StatelessWidget {
  const RadarWorkloads({
    super.key,
    required this.report,
    required this.planId,
    required this.records,
    required this.scenario,
  });

  final WorkloadReport report;
  final String planId;
  final List<CustomItem> records;
  final bool scenario;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.5,
    );
    final saved = [
      for (final item in records)
        if (item.scoreOf(planId) case final score?) _personal(item, score),
    ];
    final hasAdvice = report.games.isNotEmpty || report.measurements.isNotEmpty;
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '这套配置能跑什么',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          report.headline,
          style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
        ),
        const SizedBox(height: 4),
        Text(report.hint, style: small),
      ],
    );
    final checks = report.checks.where((line) => line != report.hint).toList();
    if (!hasAdvice && checks.isEmpty && saved.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: header,
      );
    }
    return GlassExpandable(
      key: const ValueKey('radar-workloads'),
      initiallyExpanded: scenario,
      header: header,
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final line in checks)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(line, style: small),
              ),
            if (saved.isNotEmpty) _Group('我的记录', '按这份方案保存的手填成绩，换件后需复测', saved),
            if (report.games.isNotEmpty)
              _Group('画质建议', '按官方配置和本机硬件库估算，帧数是调试目标', report.games),
            if (report.measurements.isNotEmpty)
              _Group(
                '同款实测参考',
                '${report.chip}，评测平台与这套方案有差异',
                report.measurements,
              ),
            if (report.creative.isNotEmpty)
              _Group('剪辑、建模和 AI', '按硬件资源评估，软件版本和驱动需另行确认', report.creative),
            if (hasAdvice)
              _Detail(
                WorkloadNote(
                  '怎样判断流畅',
                  '看均帧，也看复杂场景的低帧',
                  [
                    '固定游戏版本、路线和画质，关闭帧生成，重复跑三次，记下平均帧率和 1% 低帧',
                    '这里的 1% 低帧采用 ComputerBase 的第 1 百分位，代表落在慢端的表现，瞬时最低帧还可能更低',
                    '平均超过目标、低帧明显偏低时，先看帧时间曲线和显存占用，再降渲染分辨率复测',
                    '降分辨率后帧率明显上升，优先调画质，变化很小则检查帧率上限、处理器和后台负载',
                    if (report.games.isNotEmpty)
                      '官方档位按 CPU-Z 单核和多核、Time Spy、显存和内存分档，核对 SSD 需求，未把雷达分换算为帧数',
                  ].join('\n\n'),
                  const [TestSource.lows, TestSource.scaling],
                ),
              ),
          ],
        ),
      ),
    );
  }

  WorkloadNote _personal(CustomItem item, double score) {
    final game = item.category == '游戏';
    final goal = game ? customFpsTarget(item.description) : null;
    final label = game
        ? '平均 ${customScoreText(score)} 帧'
        : '${customScoreText(score)} 分';
    final verdict = goal == null
        ? ''
        : (score >= goal ? '，达到均帧目标' : '，未达 ${customScoreText(goal)} 帧目标');
    return WorkloadNote(
      item.name,
      '$label$verdict',
      [
        if (item.description.trim().isNotEmpty) item.description.trim(),
        game ? '这里仅记录平均帧率，低帧和卡顿需单独检查' : '同一任务和计分标准下比较，高分优先',
      ].join('\n\n'),
      const [],
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.name, this.note, this.items);
  final String name, note;
  final List<WorkloadNote> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 14),
        Text(
          name,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          note,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        for (final entry in items) ...[
          _Detail(entry),
          const Divider(height: 1, thickness: 0.5),
        ],
      ],
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail(this.entry);
  final WorkloadNote entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.5,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return GlassPressFeedback(
      clipRadius: kInnerRadius,
      child: GlassExpandable(
        framed: false,
        header: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              entry.title,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 3),
            Text(entry.advice, style: style),
          ],
        ),
        body: Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(entry.details, style: style),
              if (entry.links.isNotEmpty)
                Wrap(
                  spacing: 12,
                  children: [
                    for (final source in entry.links) _SourceLink(source),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceLink extends StatelessWidget {
  const _SourceLink(this.source);
  final TestSource source;

  Future<void> _open(BuildContext context) async {
    try {
      if (await launchUrl(
        Uri.parse(source.url),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // 没有浏览器时保留当前内容
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('无法打开原文，请检查浏览器')));
    }
  }

  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: const Size(48, 48),
      alignment: Alignment.centerLeft,
      textStyle: Theme.of(context).textTheme.labelMedium,
    ),
    onPressed: () => _open(context),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(source.label)),
        const SizedBox(width: 4),
        const Icon(Icons.open_in_new_rounded, size: 14),
      ],
    ),
  );
}
