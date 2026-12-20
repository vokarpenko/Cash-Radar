import '../../app/app_navigation.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../../app/main_scroll_area.dart';
import '../../app/theme_preference.dart';
import '../../shared/mobile_refresh.dart';
import '../../shared/loading_skeleton.dart';
import '../../shared/adaptive_dialog.dart';
import '../../widgets/currency_selector.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../config/app_config.dart';
import '../notifications/notification_bridge.dart';
import '../transactions/armenian_translation.dart';
import '../transactions/notification_matches_repository.dart';
import '../auth/local_lock.dart';
import '../auth/auth_service.dart';
import '../auth/fast_login.dart';
import '../auth/fast_login_settings.dart';
import '../../app/auth_navigation.dart';
import '../categorization/rules_navigation.dart';
import 'categories_dialog.dart';
import 'currency_repository.dart';

enum SettingsSection {
  general('Основные', 'Валюта, тема и перевод операций', Icons.tune),
  categories(
    'Категории и правила',
    'Категории и автоматическая обработка',
    Icons.category_outlined,
  ),
  notifications(
    'Уведомления',
    'Операции и подключённые устройства',
    Icons.notifications_outlined,
  ),
  security('Безопасность', 'PIN-код и биометрия', Icons.lock_outline),
  account('Аккаунт', 'Управление сеансами', Icons.person_outline);

  const SettingsSection(this.title, this.subtitle, this.icon);
  final String title, subtitle;
  final IconData icon;
  String get location => '/settings/$name';
}

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.section});
  final SettingsSection? section;
  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with WidgetsBindingObserver {
  bool _signingOut = false;
  bool _saving = false;
  bool _notificationBusy = false;
  bool _notificationAiBusy = false;
  NotificationCollectorStatus? _notificationStatus;

  Future<void> _setNotificationAi(String owner, bool enabled) async {
    if (enabled) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Автоматическая категоризация Gemini'),
          content: const Text(
            'При открытии уведомлений в Google автоматически отправляются подходящие названия и типы операций. Суммы, даты, номера карт, счета и полный текст уведомлений отдельно не передаются. Название само может содержать имя или другие личные сведения: фильтр не гарантирует их отсутствие. Google может использовать запросы бесплатного тарифа для улучшения сервисов.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Включить'),
            ),
          ],
        ),
      );
      if (confirmed != true ||
          !mounted ||
          ref.read(authNavigationProvider).userId != owner) {
        return;
      }
    }
    setState(() => _notificationAiBusy = true);
    try {
      await ref
          .read(notificationMatchesRepositoryProvider)
          .setAutoAiEnabled(owner, enabled);
      ref.invalidate(notificationAutoAiEnabledProvider(owner));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось изменить настройку Gemini.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _notificationAiBusy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadNotificationStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadNotificationStatus();
  }

  Future<void> _loadNotificationStatus() async {
    if (!NotificationBridge.supported) return;
    try {
      final status = await NotificationBridge.status();
      if (mounted) setState(() => _notificationStatus = status);
    } catch (_) {
      if (mounted) setState(() => _notificationStatus = null);
    }
  }

  Future<void> _changeNotificationSetting() async {
    setState(() => _notificationBusy = true);
    try {
      final status = await NotificationBridge.status();
      if (!status.permission) {
        await NotificationBridge.openSettings();
      } else if (status.enabled) {
        await NotificationBridge.disable(Supabase.instance.client);
      } else {
        final owner = ref.read(authNavigationProvider).userId;
        if (owner == null) throw StateError('Session unavailable');
        await NotificationBridge.enable(
          Supabase.instance.client,
          owner,
          AppConfig.fromEnvironment(),
        );
      }
      await _loadNotificationStatus();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Не удалось изменить настройку уведомлений. Попробуйте ещё раз.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _notificationBusy = false);
    }
  }

  Future<void> _configureSbpRecipient() async {
    final auth = ref.read(authNavigationProvider);
    final owner = auth.userId;
    if (owner == null || !auth.hasSession || _notificationBusy) return;
    var phone = '';
    final form = GlobalKey<FormState>();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Номер телефона СБП'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Укажите номер получателя с кодом страны. Для Альфы используется маска, для Райффайзена — проверка полного номера. Номер не отправляется; для Райффайзена сохраните его повторно после обновления. Маски разных номеров могут совпасть.',
              ),
              TextFormField(
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Номер телефона',
                  hintText: '+7 ...',
                ),
                onChanged: (value) => phone = value,
                validator: (value) {
                  final input = (value ?? '').trim();
                  final digits = input.replaceAll(RegExp(r'[^0-9]'), '');
                  if (!RegExp(r'^\+?[0-9 ()-]+$').hasMatch(input) ||
                      digits.length < 11 ||
                      digits.length > 15) {
                    return 'Введите номер с кодом страны';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
          if (_notificationStatus?.sbpRecipientMask != null)
            TextButton(
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('Удалить'),
            ),
          FilledButton(
            onPressed: () {
              if (form.currentState?.validate() == true) {
                Navigator.pop(context, phone.trim());
              }
            },
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    if (value == null || !mounted || auth.userId != owner || !auth.hasSession) {
      return;
    }
    setState(() => _notificationBusy = true);
    try {
      await NotificationBridge.setSbpRecipient(owner, value);
      await _loadNotificationStatus();
      if (mounted && auth.userId == owner) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Настройка переводов сохранена.')),
        );
      }
    } catch (_) {
      if (mounted && auth.userId == owner) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось сохранить номер. Попробуйте ещё раз.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _notificationBusy = false);
    }
  }

  Future<void> _scanActiveNotifications() async {
    final auth = ref.read(authNavigationProvider);
    final owner = auth.userId;
    if (owner == null || !auth.hasSession || _notificationBusy) return;
    setState(() => _notificationBusy = true);
    try {
      final result = await NotificationBridge.scanActive(owner);
      if (!mounted || auth.userId != owner || !auth.hasSession) return;
      await _loadNotificationStatus();
      if (!mounted || auth.userId != owner || !auth.hasSession) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.recognized == 0
                ? 'Подходящих уведомлений в шторке не найдено.'
                : 'Распознано: ${result.recognized}. В очередь отправки добавлено: ${result.queued}. Проверьте операции после синхронизации.',
          ),
        ),
      );
    } on PlatformException catch (error) {
      if (!mounted || auth.userId != owner || !auth.hasSession) return;
      final message = switch (error.code) {
        'not_connected' =>
          'Служба уведомлений ещё не подключена. Попробуйте снова.',
        'not_enabled' => 'Включите сбор уведомлений для текущего аккаунта.',
        _ => 'Не удалось проверить уведомления. Попробуйте ещё раз.',
      };
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      await _loadNotificationStatus();
    } catch (_) {
      if (mounted && auth.userId == owner && auth.hasSession) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Не удалось проверить уведомления. Попробуйте ещё раз.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _notificationBusy = false);
    }
  }

  Future<void> _revokeAllNotificationDevices() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Отключить все устройства?'),
        content: const Text(
          'Сбор уведомлений прекратится на всех Android-устройствах. Его можно включить заново на каждом из них.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Отключить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await Supabase.instance.client.rpc('revoke_all_notification_devices');
      await NotificationBridge.syncOwner(null);
      await _loadNotificationStatus();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Сбор уведомлений на устройствах отключён.'),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Не удалось отключить устройства. Попробуйте ещё раз.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _signOut({bool everywhere = false}) async {
    final auth = ref.read(authServiceProvider);
    if (everywhere && auth is SupabaseAuthService) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Выйти на всех устройствах?'),
          content: const Text(
            'Сессии и быстрый вход на подключённых устройствах будут отозваны.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Выйти'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() => _signingOut = true);
    try {
      if (everywhere && auth is SupabaseAuthService) {
        await auth.signOutEverywhere();
      } else {
        await auth.signOut();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось выйти. Повторите попытку.')),
        );
      }
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  Future<void> _setCurrency(String value) async {
    setState(() => _saving = true);
    try {
      await ref.read(currencyRepositoryProvider).saveBaseCurrency(value);
      if (mounted) ref.invalidate(baseCurrencyProvider);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Не удалось сохранить валюту. Повторите попытку.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final currency = ref.watch(baseCurrencyProvider);
    final translations = ref.watch(armenianTranslationProvider);
    final translationOwner = ref.read(authNavigationProvider).userId;
    translations.configure(translationOwner);
    final wide = MediaQuery.sizeOf(context).width >= desktopBreakpoint;
    final section = widget.section ?? (wide ? SettingsSection.general : null);
    return MobileRefresh(
      onRefresh: () => waitForRefresh([
        ref.refresh(baseCurrencyProvider.future),
        _loadNotificationStatus(),
      ]),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 16),
        controller: MainScrollArea.controllerOf(context),
        children: [
          Text(
            wide || section == null ? 'Настройки' : section.title,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          if (wide || section == null) ...[
            const SizedBox(height: 6),
            Text(
              'Управление приложением и доступом',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ],
          const SizedBox(height: 24),
          if (wide) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in SettingsSection.values)
                  ChoiceChip(
                    avatar: Icon(
                      item.icon,
                      size: 18,
                      color: item == section
                          ? Theme.of(context).colorScheme.onPrimaryContainer
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    label: Text(item.title),
                    showCheckmark: false,
                    selected: item == section,
                    onSelected: (selected) {
                      if (selected) context.go(item.location);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          if (section == null)
            Card(
              child: Column(
                children: [
                  for (final item in SettingsSection.values) ...[
                    if (item != SettingsSection.values.first)
                      const Divider(height: 1),
                    ListTile(
                      leading: Icon(item.icon),
                      title: Text(item.title),
                      subtitle: Text(item.subtitle),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.openDetail(item.location),
                    ),
                  ],
                ],
              ),
            )
          else
            Card(
              child: Column(
                children: [
                  if (section == SettingsSection.general) ...[
                    SwitchListTile(
                      secondary: const Icon(Icons.dark_mode_outlined),
                      title: const Text('Тёмная тема'),
                      value: ref.watch(appDarkModeProvider),
                      onChanged: (_) =>
                          ref.read(appDarkModeProvider.notifier).toggle(),
                    ),
                    const Divider(height: 1),
                    AnimatedBuilder(
                      animation: translations,
                      builder: (context, _) => Column(
                        children: [
                          SwitchListTile(
                            secondary: const Icon(Icons.translate),
                            title: const Text('Перевод армянских описаний'),
                            subtitle: const Text(
                              'Машинный перевод через MyMemory',
                            ),
                            value: translations.enabled,
                            onChanged: translationOwner == null
                                ? null
                                : translations.setEnabled,
                          ),
                          ListTile(
                            leading: const Icon(Icons.language),
                            title: const Text('Язык перевода'),
                            trailing: DropdownButton<String>(
                              value: translations.language,
                              underline: const SizedBox.shrink(),
                              items: const [
                                DropdownMenuItem(
                                  value: 'en',
                                  child: Text('Английский'),
                                ),
                                DropdownMenuItem(
                                  value: 'ru',
                                  child: Text('Русский'),
                                ),
                              ],
                              onChanged: translationOwner == null
                                  ? null
                                  : (value) {
                                      if (value != null) {
                                        translations.setLanguage(value);
                                      }
                                    },
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.currency_exchange),
                      title: const Text('Основная валюта'),
                      subtitle: const Text(
                        'Валюта сводки доходов, расходов и бюджета.',
                      ),
                      trailing: currency.when(
                        skipLoadingOnRefresh: false,
                        skipLoadingOnReload: false,
                        loading: () =>
                            const SkeletonLine(width: 64, height: 24),
                        error: (e, s) => TextButton(
                          onPressed: () => ref.invalidate(baseCurrencyProvider),
                          child: const Text('Повторить'),
                        ),
                        data: (value) => CurrencySelector(
                          value: value,
                          onChanged: _saving
                              ? null
                              : (selected) {
                                  if (selected != value) _setCurrency(selected);
                                },
                        ),
                      ),
                    ),
                  ],
                  if (section == SettingsSection.categories) ...[
                    ListTile(
                      leading: const Icon(Icons.category_outlined),
                      title: const Text('Категории'),
                      subtitle: const Text(
                        'Добавление и переименование категорий',
                      ),
                      onTap: _openCategories,
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.rule),
                      title: const Text('Правила категорий'),
                      subtitle: const Text(
                        'Свои правила, исправления и категоризация с AI',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        if (wide) {
                          context.go(rulesPath);
                        } else {
                          context.openDetail(rulesPath);
                        }
                      },
                    ),
                  ],
                  if (section == SettingsSection.notifications) ...[
                    if (translationOwner != null)
                      ref
                          .watch(
                            notificationAutoAiEnabledProvider(translationOwner),
                          )
                          .when(
                            loading: () => const ListTile(
                              title: Text('Автокатегоризация Gemini'),
                              subtitle: Text('Загрузка настройки…'),
                            ),
                            error: (_, _) => ListTile(
                              title: const Text('Автокатегоризация Gemini'),
                              subtitle: const Text(
                                'Не удалось загрузить настройку.',
                              ),
                              trailing: TextButton(
                                onPressed: () => ref.invalidate(
                                  notificationAutoAiEnabledProvider(
                                    translationOwner,
                                  ),
                                ),
                                child: const Text('Повторить'),
                              ),
                            ),
                            data: (enabled) => SwitchListTile(
                              title: const Text('Автокатегоризация Gemini'),
                              subtitle: const Text(
                                'Отправлять подходящие названия и типы операций в Google при открытии уведомлений. Фильтр не гарантирует отсутствие личных данных.',
                              ),
                              value: enabled,
                              onChanged: _notificationAiBusy
                                  ? null
                                  : (value) => _setNotificationAi(
                                      translationOwner,
                                      value,
                                    ),
                            ),
                          ),
                    if (NotificationBridge.supported) ...[
                      ListTile(
                        leading: const Icon(
                          Icons.notifications_active_outlined,
                        ),
                        title: const Text('Уведомления об операциях'),
                        subtitle: Text(
                          _notificationStatus == null
                              ? 'Проверяем доступ…'
                              : !_notificationStatus!.permission
                              ? 'Нужен доступ к уведомлениям в настройках Android.'
                              : _notificationStatus!.enabled
                              ? 'Включено. В очереди: ${_notificationStatus!.queued}.${_notificationStatus!.dropped > 0 ? ' Пропущено: ${_notificationStatus!.dropped}.' : ''}'
                              : 'Доступ выдан. Включите сбор в CashRadar.',
                        ),
                        trailing: TextButton(
                          onPressed:
                              _notificationBusy || _notificationStatus == null
                              ? null
                              : _changeNotificationSetting,
                          child: Text(
                            _notificationStatus?.permission != true
                                ? 'Настроить'
                                : _notificationStatus?.enabled == true
                                ? 'Выключить'
                                : 'Включить',
                          ),
                        ),
                      ),
                      ListTile(
                        leading: const Icon(Icons.swap_horiz),
                        title: const Text('Номер телефона СБП'),
                        subtitle: Text(
                          _notificationStatus?.sbpRecipientMask == null
                              ? 'Не задан'
                              : 'Маска получателя: ${_notificationStatus!.sbpRecipientMask}',
                        ),
                        enabled:
                            !_notificationBusy &&
                            _notificationStatus?.enabled == true &&
                            _notificationStatus?.ownerId ==
                                ref.read(authNavigationProvider).userId,
                        onTap: _configureSbpRecipient,
                      ),
                      ListTile(
                        leading: const Icon(Icons.notification_add_outlined),
                        title: const Text('Добавить уведомления из шторки'),
                        subtitle: const Text(
                          'Проверить оставшиеся уведомления поддерживаемых банков и Google Wallet',
                        ),
                        enabled:
                            !_notificationBusy &&
                            _notificationStatus?.permission == true &&
                            _notificationStatus?.enabled == true &&
                            ref.read(authNavigationProvider).hasSession &&
                            _notificationStatus?.ownerId != null &&
                            _notificationStatus?.ownerId ==
                                ref.read(authNavigationProvider).userId,
                        onTap: _scanActiveNotifications,
                      ),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: Text(
                          'Android предоставляет доступ ко всем уведомлениям. CashRadar обрабатывает только Google Wallet, My Ameria, acba digital и Альфа-Банк; сообщения и коды подтверждения не обрабатываются. Операции предварительные и не меняют остатки.',
                        ),
                      ),
                      const Divider(height: 1),
                    ],
                    ListTile(
                      leading: const Icon(Icons.phonelink_erase),
                      title: const Text('Отключить сбор на всех устройствах'),
                      subtitle: const Text(
                        'Отозвать доступ Android-устройств к отправке уведомлений',
                      ),
                      onTap: _revokeAllNotificationDevices,
                    ),
                  ],
                  if (section == SettingsSection.security) ...[
                    if (ref.watch(fastLoginProvider) case final controller?
                        when fastLoginEnabled || controller.record != null)
                      FastLoginSettings(controller: controller)
                    else if (ref.watch(localLockEnabledProvider)) ...[
                      ListTile(
                        leading: const Icon(Icons.lock_outline),
                        title: const Text('Установить или изменить PIN-код'),
                        subtitle: const Text(
                          'Защита приложения на этом устройстве',
                        ),
                        onTap: () {
                          final owner = ref.read(authNavigationProvider).userId;
                          if (owner != null) configureLocalLock(context, owner);
                        },
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.fingerprint),
                        title: const Text('Включить или отключить биометрию'),
                        onTap: () {
                          final owner = ref.read(authNavigationProvider).userId;
                          if (owner != null) {
                            configureBiometrics(context, owner);
                          }
                        },
                      ),
                    ] else
                      const ListTile(
                        title: Text(
                          'Настройки защиты недоступны на этом устройстве',
                        ),
                      ),
                  ],
                  if (section == SettingsSection.account) ...[
                    ListTile(
                      leading: const Icon(Icons.logout),
                      title: const Text('Выйти'),
                      subtitle: const Text(
                        'Завершить сессию на этом устройстве',
                      ),
                      enabled: !_signingOut,
                      onTap: _signingOut ? null : () => _signOut(),
                    ),
                    if (ref.watch(authServiceProvider) is SupabaseAuthService)
                      ListTile(
                        leading: const Icon(Icons.devices),
                        title: const Text('Выйти на всех устройствах'),
                        onTap: _signingOut
                            ? null
                            : () => _signOut(everywhere: true),
                      ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  void _openCategories() {
    if (kIsWeb || MediaQuery.sizeOf(context).width >= desktopBreakpoint) {
      context.go('/settings/categories/list');
    } else {
      showAdaptiveAction<void>(
        context: context,
        singleStop: true,
        builder: (_) => const CategoriesDialog(),
      );
    }
  }
}
