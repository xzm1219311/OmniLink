import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/chains.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart';

import 'card.dart';
import 'profile_detail.dart';
import 'proxy_groups.dart';

/// LinkChain B-tier home entries: the chain builder and the merged
/// subscription/nodes entry sit directly under the connection card, so
/// the three things the user opens the app for are one tap from home
/// instead of buried in Tools / separate cards. Both cards are pure
/// entry points: they read existing providers and open the existing
/// pages and sheets, changing no navigation or state ownership.

/// Opens the chain management page, with how many chains exist and
/// which one is live. The subtitle is a single fixed line so the card
/// keeps its height when the saved chains finish loading.
class ChainEntryCard extends ConsumerStatefulWidget {
  const ChainEntryCard({super.key});

  @override
  ConsumerState<ChainEntryCard> createState() => _ChainEntryCardState();
}

class _ChainEntryCardState extends ConsumerState<ChainEntryCard> {
  List<ChainDefinition> _chains = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    List<ChainDefinition> chains;
    try {
      chains = await ChainRepository().load();
    } catch (_) {
      // No storage (tests, first run): the entry still opens the page.
      chains = const [];
    }
    if (mounted) {
      setState(() => _chains = chains);
    }
  }

  Future<void> _open() async {
    await pushNestedPage<void>(context, const ChainsView());
    if (mounted) {
      unawaited(_load());
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentProfileId = ref.watch(
      currentProfileProvider.select((profile) => profile?.id),
    );
    ChainDefinition? active;
    for (final chain in _chains) {
      if (chain.generatedProfileId != null &&
          chain.generatedProfileId == currentProfileId) {
        active = chain;
        break;
      }
    }
    final subtitle = switch ((_chains.length, active)) {
      (0, _) => '把多个订阅的节点串成多跳链',
      (final count, final chain?) => '$count 条链 · 当前「${chain.name}」启用中',
      (final count, null) => '$count 条链 · 未启用',
    };
    return DashboardCard(
      semanticLabel: '链式代理',
      highlight: true,
      onTap: _open,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const DashboardCardHeader(
            glyph: AppGlyphs.link,
            title: '链式代理',
            chevron: true,
          ),
          const SizedBox(height: 10),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DashboardText.label(context),
          ),
        ],
      ),
    );
  }
}

/// Subscription and nodes in one card: the current profile on the
/// start side, the proxy groups on the end side, each opening the
/// sheet its old standalone card opened.
class SubscriptionNodesCard extends ConsumerWidget {
  const SubscriptionNodesCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final profile = ref.watch(currentProfileProvider);
    final groups = ref.watch(visibleGroupsStateProvider).value;
    final info = profile?.subscriptionInfo;
    final usage = (info != null && info.total > 0)
        ? '已用 ${((info.upload + info.download) / info.total * 100).round()}%'
        : null;
    Group? currentGroup;
    for (final group in groups) {
      if (group.name == profile?.currentGroupName) {
        currentGroup = group;
        break;
      }
    }
    final selected =
        currentGroup?.now ?? (groups.isEmpty ? null : groups.first.now);
    return DashboardCard(
      semanticLabel: '订阅与节点',
      highlight: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const DashboardCardHeader(
            glyph: AppGlyphs.profiles,
            title: '订阅与节点',
          ),
          const SizedBox(height: 12),
          Row(
            spacing: 10,
            children: [
              Expanded(
                child: _EntryTile(
                  glyph: AppGlyphs.profiles,
                  title: appLocalizations.profile,
                  value: profile?.realLabel ?? appLocalizations.addProfile,
                  detail: usage,
                  onTap: () => showProfilesSheet(context),
                ),
              ),
              Expanded(
                child: _EntryTile(
                  glyph: AppGlyphs.nodeGroup,
                  title: appLocalizations.proxyGroup,
                  value: groups.isEmpty
                      ? '暂无节点'
                      : '${groups.length} ${appLocalizations.groupCountUnit}',
                  detail: selected,
                  onTap: groups.isEmpty
                      ? null
                      : () => showProxiesSheet(context),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.glyph,
    required this.title,
    required this.value,
    required this.detail,
    required this.onTap,
  });

  final Glyph glyph;
  final String title;
  final String value;
  final String? detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    return PressSurface(
      fill: DashboardColors.of(context).tone,
      shape: AppShape.all(DashboardCorner.mobileBlock),
      onPressed: onTap,
      childFills: true,
      child: Semantics(
        button: onTap != null,
        label: title,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                spacing: 4,
                children: [
                  GlyphIcon(glyph, size: 16, color: colorScheme.primary),
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote
                          .of(context, emphasized: true)
                          .copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                  ),
                  GlyphIcon(
                    AppGlyphs.chevronForward,
                    size: 14,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashboardText.rowTitle(context),
              ),
              // One fixed line, empty or not, so both tiles stay level.
              Text(
                detail ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashboardText.label(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
