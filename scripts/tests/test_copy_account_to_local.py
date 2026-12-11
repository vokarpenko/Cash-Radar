"""Synthetic integration tests: RUN_LOCAL_COPY_TESTS=1 python -m unittest ..."""
import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import unittest
import uuid

import psycopg

spec = importlib.util.spec_from_file_location('copy_account', Path(__file__).parents[1] / 'copy_account_to_local.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class _Rows:
    def __init__(self, rows):
        self.rows = rows

    def fetchall(self):
        return self.rows


class _Source:
    def __init__(self, conn, actual_owner, synthetic_owner, corrupt=False):
        self.conn, self.actual_owner, self.synthetic_owner = conn, actual_owner, synthetic_owner
        self.corrupt = corrupt
        self.source_bank = uuid.uuid4()

    def execute(self, query, params=None):
        statement = query if isinstance(query, str) else query.as_string(self.conn)
        if statement.startswith('SET TRANSACTION'):
            return self.conn.execute(statement)
        if 'from auth.users where' in statement:
            return _Rows([(self.synthetic_owner,)])
        if statement == 'select id, code from public.banks':
            return _Rows([(self.source_bank, 'acba_am')])
        if params == (self.synthetic_owner,):
            params = (self.actual_owner,)
        result = self.conn.execute(query, params)
        if 'FROM "public"."accounts"' in statement:
            rows = []
            for (payload,) in result.fetchall():
                data = json.loads(payload)
                data['bank_id'] = str(uuid.uuid4() if self.corrupt else self.source_bank)
                rows.append((json.dumps(data),))
            return _Rows(rows)
        return result


@unittest.skipUnless(os.environ.get('RUN_LOCAL_COPY_TESTS') == '1', 'requires local Supabase')
class LocalCopyTest(unittest.TestCase):
    def setUp(self):
        self.dsn = module.LOCAL_DSN + ' password=' + os.environ.get('CASHRADAR_LOCAL_DB_PASSWORD', 'postgres')
        self.user = uuid.uuid4()
        self.source_user = uuid.uuid4()
        self.email = f'copy-test-{self.user}@example.test'
        with psycopg.connect(self.dsn) as conn:
            self.original_tables = module.TABLES
            module.TABLES = tuple(t for t in module.TABLES if module.columns(conn, t[0], t[1]))
            conn.execute('insert into auth.users(id,email) values (%s,%s)', (self.user, self.email))
            conn.execute('''insert into public.accounts(id,user_id,bank_id,name,account_type,currency,initial_balance)
                select %s,%s,id,'Synthetic account','bank','AMD',123.45 from public.banks where code='acba_am' ''',
                (uuid.uuid4(), self.user))
            conn.execute('''insert into public.transactions(user_id,account_id,category_id,transaction_type,
                transaction_date,amount,currency,account_amount,account_currency,raw_description)
                select %s,a.id,c.id,'expense','2026-01-01',12.34,'AMD',12.34,'AMD','Synthetic purchase'
                from public.accounts a join public.categories c on c.user_id=a.user_id and c.kind='expense'
                where a.user_id=%s limit 1''', (self.user, self.user))
            conn.execute('''insert into public.budget_versions(user_id,category_id,effective_month,currency,amount)
                select %s,id,'2026-01-01','AMD',50 from public.categories where user_id=%s and kind='expense' limit 1''',
                (self.user, self.user))

    def tearDown(self):
        module.TABLES = self.original_tables
        with psycopg.connect(self.dsn) as conn:
            conn.execute('delete from auth.users where id=%s', (self.user,))

    def copy(self, apply, corrupt=False):
        with psycopg.connect(self.dsn) as source_conn, psycopg.connect(self.dsn) as local:
            source = _Source(source_conn, self.user, self.source_user, corrupt)
            with contextlib.redirect_stdout(io.StringIO()):
                module.copy(source, local, 'source@example.test', self.email, apply)

    def test_preview_repeat_copy_and_rollback(self):
        self.copy(False)
        self.copy(True)
        self.copy(True)
        with psycopg.connect(self.dsn) as conn:
            row = conn.execute('select name,initial_balance from public.accounts where user_id=%s', (self.user,)).fetchone()
            self.assertEqual(row[0], 'Synthetic account')
            self.assertEqual(str(row[1]), '123.45')
            self.assertEqual(conn.execute('select count(*) from public.transactions where user_id=%s', (self.user,)).fetchone()[0], 1)
            self.assertEqual(conn.execute('select count(*) from public.budget_versions where user_id=%s', (self.user,)).fetchone()[0], 1)
        with self.assertRaises(ValueError):
            self.copy(True, corrupt=True)
        with psycopg.connect(self.dsn) as conn:
            self.assertEqual(conn.execute('select count(*) from public.accounts where user_id=%s', (self.user,)).fetchone()[0], 1)


if __name__ == '__main__':
    unittest.main()
