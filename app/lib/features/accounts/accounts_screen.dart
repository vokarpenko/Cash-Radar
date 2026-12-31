import '../../app/app_navigation.dart';
import '../../app/main_scroll_area.dart';
import '../../shared/mobile_refresh.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/adaptive_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/auth_navigation.dart';
import '../../app/ledger_updates.dart';
import '../../app/tab_storage.dart';
import '../../shared/section_state.dart';
import '../imports/import_form.dart';
import '../imports/import_repository.dart';
import '../transactions/transaction_form.dart';
import 'account_form.dart';
import 'accounts_repository.dart';
import 'bank_icon.dart';
import 'money.dart';

class AccountsScreen extends ConsumerStatefulWidget {
  const AccountsScreen({super.key});
  @override
  ConsumerState<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountFilters {
  bool showArchived = false;
}

class _AccountsScreenState extends ConsumerState<AccountsScreen> {
  late final _filters = tabControls(context, _AccountFilters.new);
  final Set<String> _busy = {};

  void _openTransactions(AccountSummary account) {
    context.openDetail(
      Uri(
        path: AppTab.transactions.path,
        queryParameters: {'account': account.id},
      ).toString(),
    );
  }

  Future<void> _importStatement(AccountSummary account) async {
    final auth = ref.read(authNavigationProvider);
    final owner = auth.userId;
    if (owner == null || !auth.hasSession) return;
    final result = await showNewImport(context, initialAccountId: account.id);
    if (!mounted ||
        result == null ||
        owner != auth.userId ||
        !auth.hasSession) {
      return;
    }
    ref.invalidate(importDetailProvider(result.id));
    showDuplicateNotice(context, result);
    context.openDetail('/imports/${Uri.encodeComponent(result.id)}');
  }

  Future<void> _edit([AccountSummary? account]) async {
    await showAdaptiveAction<bool>(
      context: context,
      builder: (_) => AccountForm(account: account),
    );
  }

  Future<void> _toggleActive(AccountSummary account) async {
    final auth = ref.read(authNavigationProvider);
    final owner = auth.userId;
    if (owner == null || !auth.hasSession) return;
    if (account.isActive) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Архивировать счёт?'),
          content: Text(
            '«${account.name}» исчезнет из списка активных счетов. Его можно будет восстановить.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Архивировать'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || auth.userId != owner) return;
    }
    setState(() => _busy.add(account.id));
    try {
      await ref
          .read(accountsRepositoryProvider)
          .setActive(account.id, !account.isActive);
      if (mounted && auth.userId == owner) invalidateLedger(ref);
    } catch (_) {
      if (mounted && auth.userId == owner) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Не удалось изменить статус счёта. Повторите попытку.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(account.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsProvider);
    return MobileRefresh(
      onRefresh: () => waitForRefresh([ref.refresh(accountsProvider.future)]),
      child: LayoutBuilder(
        builder: (context, constraints) => CustomScrollView(
          key: accounts.asData == null
              ? null
              : const PageStorageKey('accounts'),
          controller: MainScrollArea.controllerOf(context),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.symmetric(
                horizontal:
                    MediaQuery.sizeOf(context).width >= desktopBreakpoint
                    ? ((constraints.maxWidth - 1120) / 2).clamp(
                        40.0,
                        double.infinity,
                      )
                    : 0,
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      runSpacing: 12,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Счета',
                              style: Theme.of(context).textTheme.headlineMedium,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Банковские счета и наличные кошельки',
                              style: Theme.of(context).textTheme.bodyLarge,
                            ),
                          ],
                        ),
                        FilledButton.icon(
                          onPressed: () => _edit(),
                          icon: const Icon(Icons.add),
                          label: const Text('Добавить счёт'),
                        ),
                      ],
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Показать архивные'),
                      value: _filters.showArchived,
                      onChanged: (v) =>
                          setState(() => _filters.showArchived = v),
                    ),
                  ),
                  accounts.when(
                    skipLoadingOnRefresh: false,
                    skipLoadingOnReload: false,
                    loading: () =>
                        const SliverToBoxAdapter(child: SkeletonList()),
                    error: (error, stack) => SliverToBoxAdapter(
                      child: SectionState(
                        icon: Icons.cloud_off_outlined,
                        title: 'Не удалось загрузить счета',
                        message:
                            'Проверьте подключение к интернету и попробуйте ещё раз.',
                        action: OutlinedButton(
                          onPressed: () => ref.invalidate(accountsProvider),
                          child: const Text('Повторить'),
                        ),
                      ),
                    ),
                    data: (all) {
                      final items = all
                          .where((a) => _filters.showArchived || a.isActive)
                          .toList();
                      if (items.isEmpty) {
                        return const SliverToBoxAdapter(
                          child: SectionState(
                            icon: Icons.account_balance_wallet_outlined,
                            title: 'Счетов пока нет',
                            message:
                                'Добавьте банковский счёт или наличный кошелёк.',
                          ),
                        );
                      }
                      return SliverList.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final account = items[index];
                          final type = switch (account.type) {
                            'bank' =>
                              'Банковский счёт${account.bankName == null ? '' : ' · ${account.bankName}'}',
                            'card' =>
                              'Карта${account.bankName == null ? '' : ' · ${account.bankName}'}',
                            'cash' => 'Наличные',
                            _ => 'Кошелёк',
                          };
                          final balance = Money.formatStored(
                            account.currentBalance,
                          );
                          return Card(
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: _busy.contains(account.id)
                                  ? null
                                  : () => _openTransactions(account),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      leading: BankIcon(
                                        bankName: account.bankName,
                                        isBank: isBankAccountType(account.type),
                                      ),
                                      title: Text(account.name),
                                      trailing: const Icon(
                                        Icons.chevron_right,
                                        semanticLabel:
                                            'Открыть операции по счёту',
                                      ),
                                      subtitle: Text(
                                        '$type${account.isActive ? '' : ' · В архиве'}',
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 8,
                                      ),
                                      child: Text(
                                        '$balance ${account.currency}',
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleMedium,
                                      ),
                                    ),
                                    Wrap(
                                      spacing: 8,
                                      children: [
                                        if (account.isActive) ...[
                                          IconButton(
                                            tooltip: 'Добавить операцию',
                                            onPressed:
                                                _busy.contains(account.id)
                                                ? null
                                                : () =>
                                                      showAdaptiveAction<bool>(
                                                        context: context,
                                                        builder: (_) =>
                                                            TransactionForm(
                                                              initialAccountId:
                                                                  account.id,
                                                            ),
                                                      ),
                                            icon: const Icon(
                                              Icons.add_circle_outline,
                                            ),
                                          ),
                                          if (isBankAccountType(account.type))
                                            IconButton(
                                              tooltip: 'Загрузить выписку',
                                              onPressed:
                                                  _busy.contains(account.id)
                                                  ? null
                                                  : () => _importStatement(
                                                      account,
                                                    ),
                                              icon: const Icon(
                                                Icons.file_upload_outlined,
                                              ),
                                            ),
                                        ],
                                        TextButton.icon(
                                          onPressed: _busy.contains(account.id)
                                              ? null
                                              : () => _edit(account),
                                          icon: const Icon(Icons.edit_outlined),
                                          label: const Text('Изменить'),
                                        ),
                                        TextButton.icon(
                                          onPressed: _busy.contains(account.id)
                                              ? null
                                              : () => _toggleActive(account),
                                          icon: Icon(
                                            account.isActive
                                                ? Icons.archive_outlined
                                                : Icons.unarchive_outlined,
                                          ),
                                          label: Text(
                                            account.isActive
                                                ? 'В архив'
                                                : 'Восстановить',
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ],
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(height: MainScrollArea.bottomSpacing(context)),
            ),
          ],
        ),
      ),
    );
  }
}
