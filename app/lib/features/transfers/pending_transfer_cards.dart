import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/auth_navigation.dart';
import '../../app/ledger_updates.dart';
import '../../shared/adaptive_dialog.dart';
import '../accounts/bank_icon.dart';
import '../accounts/money.dart';
import '../analytics/analytics_repository.dart';
import '../analytics/period_report.dart';
import '../notifications/notification_bridge.dart';
import '../transactions/transactions_repository.dart';
import 'armenian_transfers.dart';

class PendingTransferCards extends ConsumerWidget {
  const PendingTransferCards(this.owner, {super.key});
  final String owner;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = pendingTransfersProvider(owner);
    return ref
        .watch(query)
        .when(
          loading: () => const SizedBox.shrink(),
          error: (_, _) => TextButton(
            onPressed: () => ref.invalidate(query),
            child: const Text(
              'Не удалось проверить переводы в пути. Повторить',
            ),
          ),
          data: (items) => Column(
            children: [
              for (final item in items)
                _TransferCard(item, owner, key: ValueKey(item.id)),
            ],
          ),
        );
  }
}

class _TransferCard extends ConsumerStatefulWidget {
  const _TransferCard(this.item, this.owner, {super.key});
  final PendingTransfer item;
  final String owner;
  @override
  ConsumerState<_TransferCard> createState() => _TransferCardState();
}

class _TransferCardState extends ConsumerState<_TransferCard> {
  bool _busy = false;
  bool get _active =>
      mounted && ref.read(authNavigationProvider).userId == widget.owner;

  Future<void> _action(String action) async {
    if (_busy || !_active) return;
    setState(() => _busy = true);
    final item = widget.item;
    try {
      if (action == 'tomorrow') {
        final now = DateTime.now();
        final tomorrow = DateTime(now.year, now.month, now.day + 1, 10);
        final ok = await NotificationBridge.remindTransfer(
          widget.owner,
          item.id,
          item.bank,
          tomorrow.difference(now),
        );
        if (mounted && _active) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                ok
                    ? 'Напомним завтра в 10:00.'
                    : 'Проверьте разрешение на уведомления Cash Radar.',
              ),
            ),
          );
        }
      } else if (action == 'stop') {
        final stop = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('Убрать перевод из ожидания?'),
            content: const Text(
              'Списание в Райффайзенбанке сохранится. Зачисление создано не будет.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('Отмена'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('Убрать'),
              ),
            ],
          ),
        );
        if (stop != true || !_active) return;
        await ref.read(armenianTransfersProvider).stop(item.id);
        unawaited(NotificationBridge.cancelTransfer(item.id));
        if (_active) ref.invalidate(pendingTransfersProvider(widget.owner));
      } else {
        await showAdaptiveAction<void>(
          context: context,
          builder: (_) => _Receipt(item, widget.owner),
        );
      }
    } catch (_) {
      if (mounted && _active) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось обновить перевод. Повторите попытку.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final estimate = item.quote?.estimate(item.rubles);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: BankLabel(
                    bankName: item.bank == 'acba_am'
                        ? 'ACBA Bank'
                        : 'Ameria Bank',
                    label: 'В пути → ${item.name}',
                  ),
                ),
                PopupMenuButton<String>(
                  enabled: !_busy,
                  onSelected: _action,
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'stop',
                      child: Text('Убрать из ожидания'),
                    ),
                  ],
                ),
              ],
            ),
            Text(
              'Райффайзенбанк · ${Money.formatStored(item.rubles)} RUB · ${item.sent}',
            ),
            if (estimate != null)
              Text(
                '≈ ${Money.formatStored(estimate)} AMD',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            if (item.quote != null)
              Text(
                item.quote!.label,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                FilledButton(
                  onPressed: _busy ? null : () => _action('confirm'),
                  child: const Text('Деньги пришли'),
                ),
                if (NotificationBridge.supported)
                  TextButton(
                    onPressed: _busy ? null : () => _action('tomorrow'),
                    child: const Text('Напомнить завтра'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Receipt extends ConsumerStatefulWidget {
  const _Receipt(this.item, this.owner);
  final PendingTransfer item;
  final String owner;
  @override
  ConsumerState<_Receipt> createState() => _ReceiptState();
}

class _ReceiptState extends ConsumerState<_Receipt> {
  final _amount = TextEditingController();
  late final AuthNavigation _auth;
  late DateTime _day;
  TransferQuote? _quote;
  bool _saving = false, _loading = false, _edited = false;
  String? _error;
  List<TransactionEntry>? _matches;
  DateTime get _today {
    final now = DateTime.now().toUtc().add(const Duration(hours: 4));
    return DateTime(now.year, now.month, now.day);
  }

  bool get _active =>
      mounted && _auth.hasSession && _auth.userId == widget.owner;

  @override
  void initState() {
    super.initState();
    _auth = ref.read(authNavigationProvider)..addListener(_session);
    _day = _today;
    _quote = widget.item.quote;
    _amount.text = _quote?.estimate(widget.item.rubles) ?? '';
    if (_quote == null) unawaited(_refresh());
  }

  void _session() {
    if (_active) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    });
  }

  @override
  void dispose() {
    _auth.removeListener(_session);
    _amount.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    try {
      final quote = await ref
          .read(armenianTransfersProvider)
          .quote(widget.item.bank);
      if (!_active) return;
      _quote = quote;
      if (!_edited) {
        _matches = null;
        _amount.text = quote.estimate(widget.item.rubles);
      }
      _error = null;
    } catch (_) {
      if (_active) {
        _error = 'Курс недоступен. Введите фактическую сумму вручную.';
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _chooseDate() async {
    if (DateTime.parse(widget.item.sent).isAfter(_today)) {
      setState(() => _error = 'Проверьте дату списания и время на устройстве.');
      return;
    }
    final selected = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime.parse(widget.item.sent),
      lastDate: _today,
    );
    if (_active && selected != null) {
      setState(() {
        _day = selected;
        _matches = null;
      });
    }
  }

  Future<void> _save({
    TransactionEntry? existing,
    bool separate = false,
  }) async {
    if (!_active || _saving) return;
    final money = Money.tryParse(_amount.text.replaceAll(RegExp(r'\s'), ''));
    if (money == null || ExchangeRates.cents(money.value) <= BigInt.zero) {
      setState(
        () =>
            _error = 'Укажите сумму больше нуля, до двух знаков после запятой.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final repo = ref.read(armenianTransfersProvider);
    final item = widget.item;
    try {
      await repo.finish(
        item.id,
        money.value,
        existing?.date ?? dateKey(_day),
        existing: existing?.id,
        allowDuplicate: separate,
      );
      unawaited(NotificationBridge.cancelTransfer(item.id));
      if (!mounted || !_active) return;
      invalidateLedger(ref);
      Navigator.pop(context);
    } on PostgrestException catch (e) {
      if (!_active) return;
      if (e.code == 'P0001' && e.message == 'Possible duplicate transaction') {
        try {
          _matches = await repo.candidates(item, money.value, dateKey(_day));
        } catch (_) {
          _error = 'Не удалось проверить совпадения. Повторите попытку.';
        }
      } else {
        _error =
            'Проверьте дату, активность счёта и статус перевода. Обновите список.';
      }
    } catch (_) {
      if (_active) {
        _error = 'Не удалось подтвердить зачисление. Обновите список.';
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return AdaptiveFormDialog(
      title: const Text('Подтвердить зачисление'),
      width: 460,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Райффайзенбанк → ${item.name}'),
          Text(
            'Отправлено ${Money.formatStored(item.rubles)} RUB · ${item.sent}',
          ),
          const SizedBox(height: 14),
          if (_quote != null) Text(_quote!.label),
          if (_loading)
            const Text('Загружаем курс Rate.am…')
          else if (!_edited)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _saving ? null : _refresh,
                child: const Text('Обновить курс'),
              ),
            ),
          TextField(
            controller: _amount,
            enabled: !_saving,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Зачислено, AMD',
              helperText: 'Сверьте сумму с банком',
            ),
            onChanged: (_) => setState(() {
              _edited = true;
              _error = null;
              _matches = null;
            }),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Дата зачисления'),
            subtitle: Text(dateKey(_day)),
            trailing: const Icon(Icons.calendar_today_outlined),
            onTap: _saving ? null : _chooseDate,
          ),
          if (_matches != null) ...[
            const Text(
              'Уже есть зачисление на эту сумму с близкой датой. Свяжите подходящую операцию или создайте отдельную.',
            ),
            for (final row in _matches!)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(row.description ?? row.accountName),
                subtitle: Text(
                  '${row.date} · ${Money.formatStored(row.accountAmount)} AMD',
                ),
                trailing: const Icon(Icons.link),
                onTap: _saving ? null : () => _save(existing: row),
              ),
            if (_matches!.isEmpty)
              const Text('Нет свободных операций для связи.'),
          ],
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: _saving || (_loading && !_edited)
              ? null
              : () => _save(separate: _matches != null),
          child: Text(
            _saving
                ? 'Сохранение…'
                : _matches == null
                ? 'Подтвердить'
                : 'Создать отдельно',
          ),
        ),
      ],
    );
  }
}
