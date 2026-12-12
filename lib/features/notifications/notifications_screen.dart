import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/ctx.dart';
import '../../core/theme/tokens.dart';
import '../../core/widgets/controls.dart';
import '../../core/widgets/motion.dart';
import '../../core/widgets/states.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../class_space/post_card.dart';

/// Join requests, decisions and new posts. Built from live data, nothing is stored on a server.
class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  String _text(BuildContext context, Activity a) => context.t('n_${a.kind}', {'name': a.name, 'title': a.classTitle, 'post': a.postTitle});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(activityProvider);
    final seen = ref.watch(seenProvider);
    final c = context.c;
    return SafeArea(
      bottom: false,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Sp.l, Sp.l, Sp.s, Sp.s),
          child: Row(children: [
            Expanded(child: Text(context.t('notifications'), style: context.tx.headlineLarge)),
            TextButton(onPressed: () => ref.read(seenProvider.notifier).markNow(), child: Text(context.t('mark_read'))),
          ]),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(activityProvider);
              await ref.read(activityProvider.future);
            },
            child: async.when(
              loading: () => const Padding(padding: EdgeInsets.all(Sp.l), child: ListSkeleton(count: 4)),
              error: (_, __) => ErrorState(onRetry: () => ref.invalidate(activityProvider)),
              data: (list) => list.isEmpty
                  ? ListView(children: [EmptyState(icon: Icons.notifications_none_rounded, title: context.t('no_notifs'))])
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(Sp.l, Sp.s, Sp.l, 120),
                      itemCount: list.length,
                      itemBuilder: (_, i) {
                        final a = list[i];
                        final unread = a.at.isAfter(seen);
                        return FadeSlideIn(
                          index: i,
                          child: InkWell(
                            onTap: () {
                              if (a.kind == 'join_request') {
                                context.push('/class/${a.classId}/members');
                              } else if (a.kind == 'join_rejected') {
                                context.push('/class/${a.classId}');
                              } else {
                                context.push('/class/${a.classId}/space');
                              }
                            },
                            child: Container(
                              margin: const EdgeInsets.only(bottom: Sp.s),
                              padding: const EdgeInsets.all(Sp.m),
                              decoration: BoxDecoration(color: unread ? c.primary.o(0.08) : c.surface, borderRadius: BorderRadius.circular(Rd.m), border: Border.all(color: c.hairline)),
                              child: Row(children: [
                                Icon(a.kind == 'new_post' ? Icons.campaign_rounded : Icons.person_add_alt_1_rounded, color: c.primary),
                                const SizedBox(width: Sp.m),
                                Expanded(child: Text(_text(context, a), style: context.tx.bodyMedium)),
                                Text(shortDate(context, a.at), style: context.tx.bodySmall),
                              ]),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
        ),
      ]),
    );
  }
}
