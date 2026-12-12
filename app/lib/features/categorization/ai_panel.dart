import '../../shared/loading_skeleton.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/auth_navigation.dart';
import '../imports/import_repository.dart';
import 'ai_rules_repository.dart';
import 'ai_eligibility.dart';

class AiImportPanel extends ConsumerStatefulWidget {
  const AiImportPanel({
    super.key,
    required this.batchId,
    required this.completed,
    this.preselect = true,
  });
  final String batchId;
  final bool completed;
  final bool preselect;
  @override
  ConsumerState<AiImportPanel> createState() => _AiImportPanelState();
}

class _AiImportPanelState extends ConsumerState<AiImportPanel> {
  SupabaseClient get _client => Supabase.instance.client;
  final Set<String> _selected = {};
  List<Map<String, dynamic>>? _candidates;
  bool _busy = false;
  String? _error, _message;
  String? _owner;

  @override
  void initState() {
    super.initState();
    _owner = ref.read(authNavigationProvider).userId;
    _load();
  }

  bool get _sameUser =>
      mounted &&
      _owner != null &&
      ref.read(authNavigationProvider).userId == _owner;
  Future<void> _load() async {
    try {
      final result =
          await _client.rpc(
                'ai_import_candidates',
                params: {'p_batch_id': widget.batchId},
              )
              as List;
      if (!_sameUser) return;
      setState(() {
        _candidates = result
            .map((x) => Map<String, dynamic>.from(x as Map))
            .toList();
        _selected
          ..clear()
          ..addAll(
            widget.preselect ? initiallySelectedAiGroups(_candidates!) : {},
          );
      });
    } catch (_) {
      if (_sameUser) {
        setState(() => _error = 'Не удалось получить список названий.');
      }
    }
  }

  Future<void> _send() async {
    final entries = _candidates!
        .where((c) => _selected.contains(c['group_id']))
        .toList();
    if (entries.isEmpty || entries.length > 25 || !_sameUser) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      final session = _client.auth.currentSession;
      if (session == null || session.user.id != _owner) return;
      final response = await _client.functions.invoke(
        'categorize-merchant',
        headers: {'Authorization': 'Bearer ${session.accessToken}'},
        body: {
          'batch_id': widget.batchId,
          'groups': [
            for (final c in entries)
              {'group_id': c['group_id'], 'merchant': c['merchant']},
          ],
        },
      );
      if (!mounted || !_sameUser) return;
      final data = response.data as Map;
      final message =
          'Создано правил: ${data['rules']}; предложений: ${data['suggestions']}; не распознано: ${data['unrecognized']}. Модель: ${data['model']}. ${data['missing_categories'] == 0 ? '' : 'Для ${data['missing_categories']} названий не найдена подходящая категория.'}';
      setState(() => _message = message);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      ref.invalidate(aiMerchantsProvider);
      ref.invalidate(importDetailProvider(widget.batchId));
      await _load();
    } on FunctionException catch (e) {
      if (_sameUser) {
        setState(
          () =>
              _error = e.details is Map && (e.details as Map)['error'] is String
              ? (e.details as Map)['error'] as String
              : 'Не удалось получить ответ AI.',
        );
      }
    } catch (_) {
      if (_sameUser) {
        setState(() => _error = 'Не удалось выполнить AI-категоризацию.');
      }
    } finally {
      if (_sameUser) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _candidates;
    return ExpansionTile(
      title: const Text('Категоризация с Gemini'),
      subtitle: const Text('Проверьте описания операций перед отправкой'),
      childrenPadding: const EdgeInsets.symmetric(horizontal: 12),
      children: [
        const Text(
          'Выбранные описания и тип операции будут отправлены в Google целиком, включая номера и личные данные, если они есть в описании. На бесплатном тарифе Google может использовать запросы для улучшения сервисов. Снимите отметки с описаний, которые не хотите отправлять.',
        ),
        if (!widget.preselect)
          const Text(
            'Для Райффайзенбанка выберите описания вручную. Описания длиннее 80 символов в список не входят.',
          ),
        if (widget.completed)
          const Text(
            'Созданные правила применятся к следующим импортам. Уже импортированные операции автоматически не изменятся.',
          ),
        if (rows == null && _error == null)
          const SkeletonList(count: 2, card: false),
        if (rows != null && rows.isEmpty)
          const Text('Неизвестных названий для проверки нет.'),
        if (rows != null && rows.length > 25)
          const Text(
            'За один запрос можно отправить до 25 названий; остальные будут доступны следующим пакетом.',
          ),
        if (rows != null)
          for (final c in rows)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _selected.contains(c['group_id']),
              title: Text(c['merchant'] as String),
              subtitle: Text(
                '${c['kind'] == 'income' ? 'Доход' : 'Расход'} · операций: ${c['item_count']}',
              ),
              onChanged: _busy
                  ? null
                  : (value) => setState(() {
                      if (value == true && _selected.length < 25) {
                        _selected.add(c['group_id'] as String);
                      }
                      if (value == false) {
                        _selected.remove(c['group_id']);
                      }
                    }),
            ),
        if (rows != null && rows.isNotEmpty)
          FilledButton.tonal(
            onPressed: _busy || _selected.isEmpty ? null : _send,
            child: Text(
              _busy
                  ? 'Обработка…'
                  : 'Отправить выбранные (${_selected.length}/25)',
            ),
          ),
        TextButton(
          onPressed: _busy ? null : _load,
          child: const Text('Обновить список'),
        ),
        if (_message != null) Text(_message!),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }
}
