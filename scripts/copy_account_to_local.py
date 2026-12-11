#!/usr/bin/env python3
"""Copy one account from a read-only PostgreSQL snapshot to local Supabase."""
import argparse
import getpass
import hashlib
import json
import os
import secrets
import sys
from urllib.parse import urlsplit
from uuid import UUID

try:
    import psycopg
    from psycopg import sql
except ImportError:
    sys.exit('Нужен psycopg: python3 -m pip install "psycopg[binary]"')

# Device registrations are copied only as revoked records with new random hashes.
TABLES = (
    ('public', 'profiles', 'id'),
    ('public', 'accounts', 'user_id'),
    ('public', 'categories', 'user_id'),
    ('public', 'import_batches', 'user_id'),
    ('public', 'import_items', 'user_id'),
    ('public', 'transactions', 'user_id'),
    ('public', 'transfer_groups', 'user_id'),
    ('public', 'transfer_rejections', 'user_id'),
    ('public', 'category_rules', 'user_id'),
    ('public', 'merchant_aliases', 'user_id'),
    ('public', 'category_feedback', 'user_id'),
    ('public', 'deduplication_decisions', 'user_id'),
    ('public', 'ai_merchant_rules', 'user_id'),
    ('public', 'ai_suggestions', 'user_id'),
    ('public', 'ai_unrecognized_merchants', 'user_id'),
    ('public', 'budget_versions', 'user_id'),
    ('public', 'bank_own_transfer_patterns', 'user_id'),
    ('public', 'notification_devices', 'user_id'),
    ('public', 'notification_events', 'user_id'),
    ('public', 'notification_event_aliases', 'user_id'),
    ('private', 'auto_transfer_exclusions', 'user_id'),
    ('private', 'statement_notification_reconciliations', 'user_id'),
)
# Local background-worker state may reference rows replaced by the copy.
LOCAL_ONLY = (
    ('public', 'gmail_import_jobs', 'user_id'),
    ('public', 'gmail_poll_cursors', 'user_id'),
    ('public', 'gmail_collector_runs', 'user_id'),
    ('private', 'ai_request_locks', 'user_id'),
)
LOCAL_DSN = 'host=127.0.0.1 port=54322 dbname=postgres user=postgres connect_timeout=5'


def columns(conn, schema, table):
    return conn.execute('''
        select column_name from information_schema.columns
        where table_schema=%s and table_name=%s and is_generated='NEVER'
          and is_identity='NO' order by ordinal_position
    ''', (schema, table)).fetchall()


def owner_id(conn, email):
    users = conn.execute('select id from auth.users where lower(email)=lower(%s)', (email,)).fetchall()
    if len(users) != 1:
        raise ValueError('Аккаунт не найден или email неоднозначен.')
    return users[0][0]


def assert_local(conn):
    # Reject unexpected servers before any mutation. Supabase owns these schemas.
    result = conn.execute("select current_database(), current_user, to_regclass('auth.users') is not null, to_regclass('supabase_migrations.schema_migrations') is not null").fetchone()
    if result != ('postgres', 'postgres', True, True):
        raise ValueError('Локальная база не похожа на Supabase проекта; запись остановлена.')


def validate_foreign_keys(conn, copied, local_id):
    # FK triggers are suspended during import to support cycles; validate each
    # copied row before committing the transaction.
    for schema, table, owner in copied:
        fks = conn.execute('''
          select n2.nspname, p.relname,
                 array_agg(a.attname order by k.ord), array_agg(b.attname order by k.ord)
          from pg_constraint c
          join pg_class t on t.oid=c.conrelid join pg_namespace n on n.oid=t.relnamespace
          join pg_class p on p.oid=c.confrelid join pg_namespace n2 on n2.oid=p.relnamespace
          join unnest(c.conkey,c.confkey) with ordinality as k(src,dst,ord) on true
          join pg_attribute a on a.attrelid=t.oid and a.attnum=k.src
          join pg_attribute b on b.attrelid=p.oid and b.attnum=k.dst
          where c.contype='f' and n.nspname=%s and t.relname=%s
          group by c.oid,n2.nspname,p.relname
        ''', (schema, table)).fetchall()
        for parent_schema, parent_table, child_cols, parent_cols in fks:
            present = sql.SQL(' AND ').join(sql.SQL('c.{} IS NOT NULL').format(sql.Identifier(c)) for c in child_cols)
            pairs = sql.SQL(' AND ').join(sql.SQL('p.{} = c.{}').format(sql.Identifier(p), sql.Identifier(c)) for c, p in zip(child_cols, parent_cols))
            owner_filter = sql.SQL('c.{}=%s AND ').format(sql.Identifier(owner)) if local_id else sql.SQL('')
            query = sql.SQL('SELECT EXISTS (SELECT 1 FROM {}.{} c WHERE {}{} AND NOT EXISTS (SELECT 1 FROM {}.{} p WHERE {}))').format(
                sql.Identifier(schema), sql.Identifier(table), owner_filter, present,
                sql.Identifier(parent_schema), sql.Identifier(parent_table), pairs)
            if conn.execute(query, (local_id,) if local_id else ()).fetchone()[0]:
                raise ValueError(f'Нарушена ссылка {schema}.{table} → {parent_schema}.{parent_table}; изменения отменены.')


def copy(source, local, source_email, local_email, apply):
    source.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY')
    assert_local(local)
    source_id, local_id = owner_id(source, source_email), owner_id(local, local_email)
    bank_codes = dict(source.execute('select id, code from public.banks').fetchall())
    local_banks = dict(local.execute('select code, id from public.banks').fetchall())
    records = {}
    for schema, table, owner in TABLES:
        source_cols = [row[0] for row in columns(source, schema, table)]
        local_cols = [row[0] for row in columns(local, schema, table)]
        if not source_cols or source_cols != local_cols:
            raise ValueError(f'Схемы {schema}.{table} не совпадают; сначала сверить миграции.')
        query = sql.SQL('SELECT row_to_json(t)::text FROM {}.{} t WHERE {}=%s').format(sql.Identifier(schema), sql.Identifier(table), sql.Identifier(owner))
        records[(schema, table)] = (local_cols, [row[0] for row in source.execute(query, (source_id,)).fetchall()])
        print(f'{schema}.{table}: {len(records[(schema, table)][1])}')
    if not apply:
        print('Предпросмотр: локальные данные не изменены. Для замены используйте --apply.')
        return
    local.execute("SET LOCAL session_replication_role = 'replica'")
    for schema, table, owner in (*LOCAL_ONLY, *TABLES):
        local.execute(sql.SQL('DELETE FROM {}.{} WHERE {}=%s').format(sql.Identifier(schema), sql.Identifier(table), sql.Identifier(owner)), (local_id,))
    for schema, table, owner in TABLES:
        cols, rows = records[(schema, table)]
        identifiers = sql.SQL(', ').join(map(sql.Identifier, cols))
        selections = sql.SQL(', ').join(sql.SQL('(r.v).{}').format(sql.Identifier(c)) for c in cols)
        # jsonb_populate_record preserves numeric precision and native PG types.
        query = sql.SQL('INSERT INTO {}.{} ({}) SELECT {} FROM (SELECT jsonb_populate_record(NULL::{}.{}, %s::jsonb || %s::jsonb) AS v) r').format(
            sql.Identifier(schema), sql.Identifier(table), identifiers, selections, sql.Identifier(schema), sql.Identifier(table))
        for payload in rows:
            parsed = json.loads(payload, parse_float=str)
            changes = {owner: str(local_id)}
            if 'bank_id' in cols and parsed.get('bank_id') is not None:
                code = bank_codes.get(UUID(parsed['bank_id']))
                if code not in local_banks:
                    raise ValueError(f'В локальном справочнике отсутствует банк {code!r}.')
                changes['bank_id'] = str(local_banks[code])
            if table == 'import_batches':
                path = parsed['object_path']
                if not path.startswith(f'{source_id}/'):
                    raise ValueError('Неожиданный путь файла выписки.')
                changes['object_path'] = f'{local_id}/' + path.split('/', 1)[1]
            if table == 'notification_devices':
                changes['token_hash'] = hashlib.sha256(secrets.token_bytes(32)).hexdigest()
                changes['revoked_at'] = '2000-01-01T00:00:00Z'
            local.execute(query, (payload, json.dumps(changes)))
    # Include other local users and tables not copied: replacing this account
    # must not leave any existing foreign-key references dangling.
    owned = local.execute('''select n.nspname,c.relname from pg_class c
        join pg_namespace n on n.oid=c.relnamespace
        join pg_attribute a on a.attrelid=c.oid and a.attname='user_id' and not a.attisdropped
        where n.nspname in ('public','private') and c.relkind in ('r','p')''').fetchall()
    all_owned = [(s, t, 'user_id') for s, t in owned]
    validate_foreign_keys(local, [('public', 'profiles', 'id'), *all_owned], None)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply', action='store_true', help='заменить данные локального аккаунта после предпросмотра')
    args = parser.parse_args()
    source_email = input('Email production-аккаунта: ').strip()
    local_email = input('Email отдельного локального аккаунта: ').strip()
    source_dsn = os.environ.get('CASHRADAR_SOURCE_DB_URL') or getpass.getpass('Production PostgreSQL URL (ввод скрыт): ')
    if not source_email or not local_email or not source_dsn:
        raise ValueError('Все поля обязательны.')
    parts = urlsplit(source_dsn)
    if parts.scheme not in ('postgres', 'postgresql') or not parts.hostname or parts.hostname in ('localhost', '127.0.0.1', '::1'):
        raise ValueError('Нужен production PostgreSQL URL с удалённым хостом.')
    local_password = os.environ.get('CASHRADAR_LOCAL_DB_PASSWORD', 'postgres')
    with psycopg.connect(source_dsn, sslmode='verify-full', connect_timeout=10) as source:
        with psycopg.connect(LOCAL_DSN, password=local_password) as local:
            copy(source, local, source_email, local_email, args.apply)
    if args.apply:
        print('Локальная копия записана. Файлы выписок и credentials не копировались.')


if __name__ == '__main__':
    try:
        main()
    except (ValueError, psycopg.Error, OSError) as exc:
        # Database errors can contain values or connection credentials; do not print them.
        if isinstance(exc, ValueError):
            print(f'Ошибка: {exc}', file=sys.stderr)
        else:
            print('Ошибка подключения или операции с базой; изменения локальной базы отменены. Проверьте доступ, миграции и права.', file=sys.stderr)
        sys.exit(1)
