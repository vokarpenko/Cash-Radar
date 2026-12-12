import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/postgrest_pages.dart';

const maxStatementBytes = 1024 * 1024;

class ImportProblem implements Exception {
  const ImportProblem(this.message);
  final String message;
}

class SelectedStatement {
  const SelectedStatement(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
  bool get isEncryptedOffice =>
      bytes.length >= 8 &&
      const [
        0xd0,
        0xcf,
        0x11,
        0xe0,
        0xa1,
        0xb1,
        0x1a,
        0xe1,
      ].asMap().entries.every((e) => bytes[e.key] == e.value);
}

abstract interface class StatementFilePicker {
  Future<SelectedStatement?> pick();
}

class PlatformStatementFilePicker implements StatementFilePicker {
  @override
  Future<SelectedStatement?> pick() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['csv', 'xlsx', 'pdf'],
    );
    if (file == null) return null;
    final size = file.lengthSync() ?? await file.length();
    if (size != null && (size <= 0 || size > maxStatementBytes)) {
      throw const ImportProblem('Файл пуст или больше 1 МиБ.');
    }
    final buffer = BytesBuilder(copy: false);
    await for (final part in file.readAsByteStream()) {
      if (buffer.length + part.length > maxStatementBytes) {
        throw const ImportProblem('Файл больше 1 МиБ.');
      }
      buffer.add(part);
    }
    if (buffer.length == 0) throw const ImportProblem('Файл пуст.');
    return SelectedStatement(file.name, buffer.takeBytes());
  }
}

class ImportBatch {
  const ImportBatch({
    required this.id,
    required this.accountId,
    required this.accountCurrency,
    required this.filename,
    required this.status,
    required this.rowCount,
    required this.errorCount,
    required this.importedCount,
    required this.errors,
    required this.createdAt,
    required this.format,
    this.periodStart,
    this.periodEnd,
    this.duplicateCount = 0,
  });
  final String id,
      accountId,
      accountCurrency,
      filename,
      status,
      createdAt,
      format;
  final int rowCount, errorCount, importedCount, duplicateCount;
  bool get confirmed => status == 'completed' || status == 'superseded';
  final String? periodStart, periodEnd;
  final List<ImportIssue> errors;
  factory ImportBatch.fromJson(Map<String, dynamic> row) => ImportBatch(
    id: row['id'] as String,
    accountId: row['account_id'] as String,
    accountCurrency: row['account_currency'] as String,
    filename: row['original_filename'] as String,
    status: row['status'] as String,
    rowCount: row['row_count'] as int,
    errorCount: row['error_count'] as int,
    importedCount: row['imported_count'] as int,
    errors: (row['errors'] as List)
        .map(
          (x) => ImportIssue(
            row: x['row'] as int,
            message: x['message'] as String,
          ),
        )
        .toList(growable: false),
    createdAt: row['created_at'] as String,
    format: row['format'] as String,
    duplicateCount: row['duplicate_count'] as int? ?? 0,
    periodStart: row['period_start'] as String?,
    periodEnd: row['period_end'] as String?,
  );
}

class ImportIssue {
  const ImportIssue({required this.row, required this.message});
  final int row;
  final String message;
}

class ImportRow {
  const ImportRow({
    required this.rowNumber,
    required this.date,
    required this.type,
    required this.amount,
    required this.currency,
    required this.accountAmount,
    required this.category,
    this.description,
    this.commissionAmount,
    this.id,
    this.candidates = const [],
    this.candidateCount,
    this.duplicateDecision,
    this.automaticNotificationMatch,
    this.candidateSignature,
    this.duplicateSignature,
    this.categorizationSource,
    this.postingDate,
    this.bankOperationCode,
    this.mcc,
  });
  final int rowNumber;
  final String date, type, amount, currency, accountAmount, category;
  final String? description,
      commissionAmount,
      id,
      duplicateDecision,
      automaticNotificationMatch,
      candidateSignature,
      duplicateSignature,
      categorizationSource,
      postingDate,
      bankOperationCode,
      mcc;
  final List<ImportCandidate> candidates;
  final int? candidateCount;
  bool get hasCandidates => (candidateCount ?? candidates.length) > 0;
  bool get needsReview => hasCandidates
      ? (duplicateDecision == null && automaticNotificationMatch == null) ||
            (duplicateDecision != null &&
                candidateSignature != duplicateSignature)
      : duplicateDecision != null;
  factory ImportRow.fromJson(
    Map<String, dynamic> row,
    List<ImportCandidate> candidates,
  ) => ImportRow(
    id: row['id'] as String,
    candidates: candidates,
    candidateCount: row['candidate_count'] as int?,
    duplicateDecision: row['duplicate_decision'] as String?,
    automaticNotificationMatch: row['automatic_notification_match'] as String?,
    candidateSignature: row['candidate_signature'] as String?,
    duplicateSignature: row['duplicate_signature'] as String?,
    categorizationSource: row['categorization_source'] as String?,
    postingDate: row['posting_date'] as String?,
    bankOperationCode: row['bank_operation_code'] as String?,
    mcc: row['mcc'] as String?,
    rowNumber: row['row_number'] as int,
    date: row['transaction_date'] as String,
    type: row['transaction_type'] as String,
    amount: row['amount'] as String,
    currency: row['currency'] as String,
    accountAmount: row['account_amount'] as String,
    category: row['category_name'] as String,
    description: row['raw_description'] as String?,
    commissionAmount: row['commission_amount'] as String?,
  );
}

class ImportCandidate {
  const ImportCandidate({
    required this.itemId,
    required this.type,
    required this.date,
    required this.source,
    this.description,
    this.rowNumber,
  });
  final String itemId, type, date, source;
  final String? description;
  final int? rowNumber;
  factory ImportCandidate.fromJson(Map<String, dynamic> row) => ImportCandidate(
    itemId: row['item_id'] as String,
    type: row['candidate_type'] as String,
    date: row['transaction_date'] as String,
    source: row['source'] as String,
    description: row['raw_description'] as String?,
    rowNumber: row['candidate_row'] as int?,
  );
}

enum StatementOutcome { review, matched, added, skipped }

typedef StatementMatch = ({String type, String? description});

class ImportDetail {
  const ImportDetail(this.batch, this.rows, {this.matches = const {}});
  final ImportBatch batch;
  final List<ImportRow> rows;
  // Older servers can still show the rows and totals, but not their links.
  final Map<String, StatementMatch>? matches;

  StatementOutcome? outcome(ImportRow row) {
    if (batch.confirmed && matches == null) return null;
    if (batch.status == 'ready' && row.needsReview) {
      return StatementOutcome.review;
    }
    // Both automatic decisions (skip an existing posting or keep a pending
    // notification) belong to the same group in the statement summary.
    if (batch.confirmed
        ? matches!.containsKey(row.id)
        : row.automaticNotificationMatch != null) {
      return StatementOutcome.matched;
    }
    return row.duplicateDecision == 'skip'
        ? StatementOutcome.skipped
        : StatementOutcome.added;
  }
}

class PrepareResult {
  const PrepareResult(this.id, this.duplicate);
  final String id;
  final bool duplicate;
}

class GmailActivity {
  const GmailActivity({
    this.lastRun,
    this.errorCode,
    this.scanned = 0,
    this.prepared = 0,
    this.failed = 0,
    this.failedAttachments = 0,
    this.attachmentFailures = const [],
  });
  final String? lastRun, errorCode;
  final int scanned, prepared, failed, failedAttachments;
  final List<GmailAttachmentFailure> attachmentFailures;
}

class GmailAttachmentFailure {
  const GmailAttachmentFailure(
    this.accountId,
    this.errorCode,
    this.count, {
    this.filename,
  });
  final String accountId;
  final String? errorCode;
  final int count;
  final String? filename;
}

abstract interface class ImportsRepository {
  Future<List<ImportBatch>> loadBatches();
  Future<GmailActivity> loadGmailActivity(String userId);
  Future<ImportDetail> loadDetail(String id);
  Future<PrepareResult> prepare(
    String accountId,
    SelectedStatement file,
    String expectedUserId, {
    String? password,
  });
  Future<void> resolveDuplicate(String itemId, String decision);
  Future<void> setItemCategory(String itemId, String categoryId);
  Future<void> reapplyCategories(String batchId);
  Future<String> repeat(String batchId);
  Future<void> confirm(String id);
  Future<void> cancel(String id);
}

class SupabaseImportsRepository implements ImportsRepository {
  SupabaseImportsRepository(this.client);
  final SupabaseClient client;
  static const _batchColumns =
      'id,account_id,account_currency,original_filename,status,row_count,error_count,imported_count,duplicate_count,errors,created_at,format,period_start,period_end';
  @override
  Future<GmailActivity> loadGmailActivity(String userId) async {
    if (userId.isEmpty) return const GmailActivity();
    final runs = await client
        .from('gmail_collector_runs')
        .select('created_at,scanned,prepared,failed,error_code')
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .order('id')
        .limit(1);
    final failures = await client
        .from('gmail_import_jobs')
        .select('account_id,error_code,filename')
        .eq('user_id', userId)
        .eq('status', 'failed')
        .order('created_at', ascending: false)
        .order('id')
        .limit(100);
    final grouped = <(String, String?, String?), int>{};
    for (final failure in failures) {
      final key = (
        failure['account_id'] as String,
        failure['error_code'] as String?,
        failure['filename'] as String?,
      );
      grouped[key] = (grouped[key] ?? 0) + 1;
    }
    final details = [
      for (final entry in grouped.entries)
        GmailAttachmentFailure(
          entry.key.$1,
          entry.key.$2,
          entry.value,
          filename: entry.key.$3,
        ),
    ];
    if (runs.isEmpty) {
      return GmailActivity(
        failedAttachments: failures.length,
        attachmentFailures: details,
      );
    }
    final run = runs.first;
    return GmailActivity(
      lastRun: run['created_at'] as String?,
      errorCode: run['error_code'] as String?,
      scanned: run['scanned'] as int,
      prepared: run['prepared'] as int,
      failed: run['failed'] as int,
      failedAttachments: failures.length,
      attachmentFailures: details,
    );
  }

  @override
  Future<List<ImportBatch>> loadBatches() async {
    final query = client
        .from('import_batches')
        .select(_batchColumns)
        .order('created_at', ascending: false)
        .order('id');
    final rows = await readPostgrestPages(query.range);
    return rows.map(ImportBatch.fromJson).toList(growable: false);
  }

  @override
  Future<ImportDetail> loadDetail(String id) async {
    final row = await client
        .from('import_batches')
        .select(_batchColumns)
        .eq('id', id)
        .single();
    if (row['status'] == 'ready' && row['format'] != 'cashradar_csv_v1') {
      await reapplyCategories(id);
    }
    final items = await client
        .from('import_item_details')
        .select(
          'id,row_number,transaction_date,transaction_type,amount,currency,account_amount,category_name,raw_description,commission_amount,duplicate_decision,candidate_count,candidate_signature,duplicate_signature,automatic_notification_match,categorization_source,posting_date,bank_operation_code,mcc',
        )
        .eq('batch_id', id)
        .order('row_number');
    final candidatesByItem = <String, List<ImportCandidate>>{};
    if (row['status'] == 'ready' &&
        items.any((item) => (item['candidate_count'] as int) > 0)) {
      Future<PostgrestList> loadCandidates(String view) {
        final query = client
            .from(view)
            .select(
              'item_id,candidate_type,transaction_date,raw_description,source,candidate_row',
            )
            .eq('batch_id', id)
            .order('item_id')
            .order('transaction_date')
            .order('candidate_type')
            .order('candidate_id');
        return readPostgrestPages(query.range);
      }

      PostgrestList candidates;
      try {
        candidates = await loadCandidates('import_duplicate_preview');
      } on PostgrestException catch (error) {
        if (error.code != 'PGRST205' && error.code != '42P01') rethrow;
        candidates = await loadCandidates('import_duplicate_candidates');
      }
      for (final row in candidates) {
        final candidate = ImportCandidate.fromJson(row);
        final sample = candidatesByItem[candidate.itemId] ??= [];
        if (sample.length < 5) sample.add(candidate);
      }
    }
    final batch = ImportBatch.fromJson(row);
    return ImportDetail(
      batch,
      items
          .map(
            (item) => ImportRow.fromJson(
              item,
              candidatesByItem[item['id']] ?? const [],
            ),
          )
          .toList(growable: false),
      matches: batch.confirmed ? await _confirmedMatches(id) : const {},
    );
  }

  Future<Map<String, StatementMatch>?> _confirmedMatches(String id) async {
    try {
      final query = client
          .rpc<PostgrestList>(
            'statement_import_matches',
            params: {'p_batch_id': id},
          )
          .order('item_id');
      return {
        for (final match in await readPostgrestPages(query.range))
          match['item_id'] as String: (
            type: match['candidate_type'] as String,
            description: match['description'] as String?,
          ),
      };
    } on PostgrestException catch (error) {
      if (error.code == 'PGRST202') return null;
      rethrow;
    }
  }

  @override
  Future<PrepareResult> prepare(
    String accountId,
    SelectedStatement file,
    String expectedUserId, {
    String? password,
  }) async {
    final session = client.auth.currentSession;
    if (session == null || session.user.id != expectedUserId) {
      throw const ImportProblem('Сессия изменилась. Выберите файл заново.');
    }
    try {
      final result = await client.functions.invoke(
        'import-statement',
        headers: {'Authorization': 'Bearer ${session.accessToken}'},
        body: {
          'account_id': accountId,
          'filename': file.name,
          'file_base64': base64Encode(file.bytes),
          if (password != null && password.isNotEmpty) 'password': password,
        },
      );
      final data = result.data as Map<String, dynamic>;
      return PrepareResult(data['id'] as String, data['duplicate'] as bool);
    } on FunctionException catch (error) {
      final details = error.details;
      if (details is Map && details['error'] is String) {
        throw ImportProblem(details['error'] as String);
      }
      throw const ImportProblem(
        'Не удалось подготовить импорт. Проверьте подключение.',
      );
    }
  }

  @override
  Future<void> reapplyCategories(String batchId) async {
    await client.rpc(
      'refresh_statement_categories',
      params: {'p_batch_id': batchId},
    );
  }

  @override
  Future<String> repeat(String batchId) async =>
      await client.rpc(
            'repeat_statement_import',
            params: {'p_batch_id': batchId},
          )
          as String;

  @override
  Future<void> resolveDuplicate(String itemId, String decision) async {
    await client.rpc(
      'resolve_import_duplicate',
      params: {'p_item_id': itemId, 'p_decision': decision},
    );
  }

  @override
  Future<void> setItemCategory(String itemId, String categoryId) async {
    await client.rpc(
      'set_import_item_category',
      params: {'p_item_id': itemId, 'p_category_id': categoryId},
    );
  }

  @override
  Future<void> confirm(String id) async {
    final result = await client.rpc(
      'confirm_statement_import',
      params: {'p_batch_id': id},
    );
    if (result is Map && result['review_required'] == true) {
      throw const ImportProblem(
        'Правила изменились: категории обновлены. Проверьте операции и подтвердите импорт ещё раз.',
      );
    }
  }

  @override
  Future<void> cancel(String id) async {
    await client.rpc('cancel_statement_import', params: {'p_batch_id': id});
  }
}

final statementFilePickerProvider = Provider<StatementFilePicker>(
  (ref) => PlatformStatementFilePicker(),
  dependencies: const [],
);
final importsRepositoryProvider = Provider<ImportsRepository>(
  (ref) => SupabaseImportsRepository(Supabase.instance.client),
  dependencies: const [],
);
final importBatchesProvider = FutureProvider.autoDispose<List<ImportBatch>>(
  (ref) => ref.watch(importsRepositoryProvider).loadBatches(),
  dependencies: [importsRepositoryProvider],
  retry: (_, _) => null,
);
final importDetailProvider = FutureProvider.autoDispose
    .family<ImportDetail, String>(
      (ref, id) => ref.watch(importsRepositoryProvider).loadDetail(id),
      dependencies: [importsRepositoryProvider],
      retry: (_, _) => null,
    );

final gmailActivityProvider = FutureProvider.autoDispose
    .family<GmailActivity, String>(
      (ref, userId) =>
          ref.watch(importsRepositoryProvider).loadGmailActivity(userId),
      dependencies: [importsRepositoryProvider],
      retry: (_, _) => null,
    );
