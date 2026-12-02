#!/usr/bin/env python3
"""Local-only end-to-end import test; removes only its own users and objects."""
import base64
import concurrent.futures
from decimal import Decimal
import hashlib
import json
import re
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

root = Path(__file__).resolve().parents[2]
config = json.loads((root / 'app/config/local-supabase.json').read_text())
base = config['SUPABASE_URL']
parsed = urllib.parse.urlparse(base)
if parsed.scheme != 'http' or parsed.hostname != '127.0.0.1' or parsed.port != 54321:
    raise SystemExit('This test only runs against local Supabase on 127.0.0.1:54321')
key = config['SUPABASE_PUBLISHABLE_KEY']
status = subprocess.run(['npx', '--yes', 'supabase@3', 'status', '--output', 'json'], cwd=root, capture_output=True, text=True, check=True)
admin_key = json.loads(status.stdout)['SERVICE_ROLE_KEY']
suffix = str(time.time_ns())
emails = [f'cashradar_import_{suffix}_{n}@example.test' for n in ('a', 'b')]
if not all(re.fullmatch(r'cashradar_import_\d+_[ab]@example\.test', email) for email in emails):
    raise SystemExit('Unsafe test email')
password = 'local-import-test-pass-123'
users = []
object_paths = set()

def request(path, method='GET', token=None, data=None, raw=None, admin=False):
    headers = {'apikey': admin_key if admin else key}
    if token or admin:
        headers['Authorization'] = 'Bearer ' + (admin_key if admin else token)
    if method == 'POST' and path.startswith('/rest/v1/accounts'):
        headers['Prefer'] = 'return=representation'
    if data is not None:
        raw = json.dumps(data, ensure_ascii=False).encode()
        headers['Content-Type'] = 'application/json'
    elif raw is not None:
        headers['Content-Type'] = 'text/csv'
    req = urllib.request.Request(base + path, data=raw, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=35) as response:
            payload = response.read()
            content_type = response.headers.get('Content-Type', '')
            return response.status, json.loads(payload) if 'application/json' in content_type and payload else payload
    except urllib.error.HTTPError as exc:
        payload = exc.read()
        try:
            body = json.loads(payload)
        except (ValueError, UnicodeDecodeError):
            body = {}
        return exc.code, body

def require(value, message):
    if not value:
        raise AssertionError(message)

def signup(email):
    code, _ = request('/auth/v1/signup', 'POST', data={'email': email, 'password': password})
    require(code in (200, 201), 'Local signup failed')
    subprocess.run(['docker','exec','supabase_db_Cash-Radar','psql','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1','-c',f"update auth.users set email_confirmed_at=now() where email='{email}';"], capture_output=True, check=True)
    code, data = request('/auth/v1/token?grant_type=password', 'POST', data={'email':email,'password':password})
    require(code == 200, 'Local login failed')
    return {'id': data['user']['id'], 'token': data['access_token']}

def invoke(user, account, raw, name='statement.csv', password=None):
    extension = 'xlsx' if raw.startswith((b'PK\x03\x04',b'\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1')) else 'csv'
    object_paths.add(f"{user['id']}/{hashlib.sha256(raw).hexdigest()}.{extension}")
    return request('/functions/v1/import-statement', 'POST', token=user['token'], data={'account_id':account,'filename':name,'file_base64':base64.b64encode(raw).decode(), **({'password':password} if password is not None else {})})

def get(user, path):
    return request(path, token=user['token'])

try:
    users = [signup(email) for email in emails]
    a, b = users
    for user in users:
        code, account = request('/rest/v1/accounts?select=id', 'POST', token=user['token'], data={'name':'Local import wallet','account_type':'cash','currency':'AMD','initial_balance':'100.00'})
        require(code == 201 and len(account) == 1, 'Local account creation failed')
        user['account'] = account[0]['id']
    code, banks = get(a, '/rest/v1/banks?select=id&code=eq.ameria_am')
    require(code == 200 and len(banks) == 1, 'Ameria bank missing')
    code, ameria = request('/rest/v1/accounts?select=id', 'POST', token=a['token'], data={'name':'Synthetic Ameria','account_type':'bank','bank_id':banks[0]['id'],'currency':'AMD','initial_balance':'100.00'})
    require(code == 201, 'Could not create Ameria test account')
    ameria_id = ameria[0]['id']
    xlsx = (root / 'supabase/tests/fixtures/ameria_synthetic.xlsx').read_bytes()
    code, wrong_account = invoke(a, a['account'], xlsx, 'ameria.xlsx')
    require(code == 400, f'Ameria wrong-account validation failed ({code}): {wrong_account}')
    code, prepared = invoke(a, ameria_id, xlsx, 'ameria.xlsx')
    require(code == 200 and prepared.get('status') == 'ready' and not prepared.get('duplicate'), f'Ameria preview failed ({code}): {prepared.get("error", "")}')
    ameria_batch = prepared['id']
    code, preview = get(a, f'/rest/v1/import_item_details?select=row_number,amount,currency,account_amount&batch_id=eq.{ameria_batch}&order=row_number')
    require(code == 200 and len(preview) == 3, 'Ameria preview includes wrong number of transactions')
    require(preview[1]['currency'] == 'USD' and Decimal(preview[1]['account_amount']) == Decimal('4800'), 'Cross-currency amount wrong')
    code, batch_info = get(a, f'/rest/v1/import_batches?select=object_path,format&id=eq.{ameria_batch}')
    require(code == 200 and batch_info[0]['format'] == 'ameria_xlsx_v1', 'Wrong Ameria format')
    path = batch_info[0]['object_path']
    code, original = get(a, f'/storage/v1/object/authenticated/statements/{path}')
    require(code == 200 and original == xlsx, 'Ameria original differs')
    code, _ = get(b, f'/storage/v1/object/authenticated/statements/{path}')
    require(code in (400,401,403,404), 'Other user could read Ameria original')
    code, done = request('/rest/v1/rpc/confirm_statement_import', 'POST', token=a['token'], data={'p_batch_id':ameria_batch})
    require(code == 200 and done.get('imported_count') == 3, 'Ameria confirmation failed')
    code, balance = get(a, f'/rest/v1/account_balances?select=current_balance&id=eq.{ameria_id}')
    require(code == 200 and Decimal(balance[0]['current_balance']) == Decimal('-3800.00'), 'Ameria balance wrong')
    code, repeat = invoke(a, ameria_id, xlsx, 'again.xlsx')
    require(code == 200 and repeat.get('duplicate') and repeat.get('id') == ameria_batch, 'Ameria duplicate was not detected')
    code, account = request('/rest/v1/accounts?select=id', 'POST', token=a['token'], data={'name':'Synthetic Ameria account','account_type':'bank','bank_id':banks[0]['id'],'currency':'AMD','initial_balance':'0'})
    require(code == 201, 'Could not create Ameria account fixture')
    account_xlsx = (root / 'supabase/tests/fixtures/ameria_account_synthetic.xlsx').read_bytes()
    code, account_import = invoke(a, account[0]['id'], account_xlsx, 'ameria-account.xlsx')
    require(code == 200 and account_import.get('status') == 'ready', f'Ameria account preview failed ({code}): {account_import.get("error", "")}')
    account_batch = account_import['id']
    code, meta = get(a, f'/rest/v1/import_batches?select=format&id=eq.{account_batch}')
    require(code == 200 and meta[0]['format'] == 'ameria_account_xlsx_v1', 'Wrong Ameria account format')
    code, rows = get(a, f'/rest/v1/import_item_details?select=category_name,categorization_source&batch_id=eq.{account_batch}&order=row_number')
    require(code == 200 and len(rows) == 5 and all(r['categorization_source'] == 'manual' for r in rows), 'Ameria account categories not preserved')
    require(rows[0]['category_name'] == 'Перевод собственных средств' and rows[1]['category_name'] == 'Перевод собственных средств', 'Ameria own transfers not recognized')
    require(rows[2]['category_name'] == 'Прочие расходы' and rows[3]['category_name'] == 'Прочие доходы', 'Ameria fee or interest incorrectly classified')
    code, confirmed = request('/rest/v1/rpc/confirm_statement_import', 'POST', token=a['token'], data={'p_batch_id':account_batch})
    require(code == 200 and confirmed.get('imported_count') == 5, 'Ameria account confirmation failed')
    code, banks = get(a, '/rest/v1/banks?select=id&code=eq.acba_am')
    require(code == 200 and len(banks) == 1, 'ACBA bank missing')
    code, acba = request('/rest/v1/accounts?select=id', 'POST', token=a['token'], data={'name':'Synthetic ACBA','account_type':'bank','bank_id':banks[0]['id'],'currency':'AMD','initial_balance':'1000.00'})
    require(code == 201, 'Could not create ACBA test account')
    acba_id = acba[0]['id']
    encrypted = (root / 'supabase/tests/fixtures/acba_encrypted_synthetic.xlsx').read_bytes()
    code, _ = invoke(a, acba_id, encrypted, 'acba.xlsx')
    require(code == 422, 'ACBA accepted missing password')
    code, _ = invoke(a, acba_id, encrypted, 'acba.xlsx', 'incorrect')
    require(code == 422, 'ACBA accepted wrong password')
    code, result = invoke(a, acba_id, encrypted, 'acba.xlsx', 'synthetic-only')
    require(code == 200 and result.get('status') == 'ready', f'Encrypted ACBA preview failed ({code}): {result.get("error", "")}')
    acba_batch = result['id']
    code, rows = get(a, f'/rest/v1/import_item_details?select=row_number,commission_amount&batch_id=eq.{acba_batch}&order=row_number')
    require(code == 200 and len(rows) == 2 and Decimal(rows[1]['commission_amount']) == Decimal('2.50'), 'Commission missing from preview')
    code, meta = get(a, f'/rest/v1/import_batches?select=object_path,format&id=eq.{acba_batch}')
    require(code == 200 and meta[0]['format'] == 'acba_xlsx_v1', 'Wrong ACBA format')
    path = meta[0]['object_path']
    code, raw = get(a, f'/storage/v1/object/authenticated/statements/{path}')
    require(code == 200 and raw == encrypted, 'ACBA original was not preserved encrypted')
    code, _ = get(b, f'/storage/v1/object/authenticated/statements/{path}')
    require(code in (400,401,403,404), 'Other user can read ACBA original')
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        confirms = list(pool.map(lambda _: request('/rest/v1/rpc/confirm_statement_import', 'POST', token=a['token'], data={'p_batch_id':acba_batch}), range(4)))
    require(all(code == 200 and done.get('imported_count') == 3 for code, done in confirms), 'ACBA commission was not posted as a transaction')
    require(sum(not done.get('already_confirmed') for _, done in confirms) == 1, 'Concurrent ACBA confirmation duplicated the fee')
    code, posted = get(a, f'/rest/v1/transaction_details?select=id&account_id=eq.{acba_id}')
    require(code == 200 and len(posted) == 3, 'ACBA confirmation posted an incorrect number of transactions')
    code, balance = get(a, f'/rest/v1/account_balances?select=current_balance&id=eq.{acba_id}')
    require(code == 200 and Decimal(balance[0]['current_balance']) == Decimal('1047.50'), 'ACBA closing balance is wrong')
    code, again = invoke(a, acba_id, encrypted, 'same.xlsx', 'synthetic-only')
    require(code == 200 and again.get('duplicate') and again.get('id') == acba_batch, 'ACBA duplicate not detected')
    code, banks = get(a, '/rest/v1/banks?select=id&code=eq.alfa_ru')
    require(code == 200 and len(banks) == 1, 'Alfa bank missing')
    code, alfa = request('/rest/v1/accounts?select=id', 'POST', token=a['token'], data={'name':'Synthetic Alfa','account_type':'bank','bank_id':banks[0]['id'],'currency':'RUB','initial_balance':'100.00'})
    require(code == 201, 'Could not create Alfa test account')
    alfa_id = alfa[0]['id']
    xlsx = (root / 'supabase/tests/fixtures/alfa_synthetic.xlsx').read_bytes()
    code, result = invoke(a, alfa_id, xlsx, 'alfa.xlsx')
    require(code == 200 and result.get('status') == 'ready', f'Alfa preview failed ({code}): {result.get("error", "")}')
    alfa_batch = result['id']
    code, rows = get(a, f'/rest/v1/import_item_details?select=posting_date,bank_operation_code,mcc,original_amount_known&batch_id=eq.{alfa_batch}')
    require(code == 200 and len(rows) == 4 and all(row['posting_date'] and row['bank_operation_code'] and not row['original_amount_known'] for row in rows), 'Alfa preview metadata missing')
    code, done = request('/rest/v1/rpc/confirm_statement_import', 'POST', token=a['token'], data={'p_batch_id':alfa_batch})
    require(code == 200 and done.get('imported_count') == 4, 'Alfa confirmation failed')
    code, rows = get(a, f'/rest/v1/transaction_details?select=posting_date,bank_operation_code,original_amount_known&account_id=eq.{alfa_id}')
    require(code == 200 and len(rows) == 4 and all(row['posting_date'] and row['bank_operation_code'] and not row['original_amount_known'] for row in rows), 'Alfa transaction metadata missing')
    code, again = invoke(a, alfa_id, xlsx, 'again.xlsx')
    require(code == 200 and again.get('duplicate') and again.get('id') == alfa_batch, 'Alfa duplicate was not detected')
    header = 'date,type,amount,currency,account_amount,category,description\n'
    content = (header + '2026-11-11,expense,10.25,AMD,,Продукты,Local test\n2026-11-12,income,2.00,AMD,,Зарплата,Local test\n').encode()
    code, result = invoke(a, a['account'], content)
    require(code == 200 and result.get('status') == 'ready' and not result.get('duplicate'), f'Import preparation failed ({code}): {result.get("error", "")}')
    batch = result['id']
    code, batches = get(a, f'/rest/v1/import_batches?select=id,status,object_path&id=eq.{batch}')
    require(code == 200 and len(batches) == 1, 'Owner cannot view batch')
    path = batches[0]['object_path']
    require(path in object_paths, 'Unexpected object path')
    code, original = get(a, f'/storage/v1/object/authenticated/statements/{path}')
    require(code == 200 and original == content, 'Owner cannot retrieve exact original')
    code, _ = get(b, f'/storage/v1/object/authenticated/statements/{path}')
    require(code in (400,401,403,404), 'Other user can read private original')
    code, _ = request(f'/storage/v1/object/authenticated/statements/{path}')
    require(code in (400,401,403,404), 'Anonymous user can read private original')
    code, _ = request(f'/storage/v1/object/public/statements/{path}')
    require(code in (400,401,403,404), 'Private bucket is publicly readable')
    code, foreign = get(b, f'/rest/v1/import_item_details?select=id&batch_id=eq.{batch}')
    require(code == 200 and foreign == [], 'Other user can read preview')
    code, _ = request('/rest/v1/rpc/confirm_statement_import', 'POST', token=b['token'], data={'p_batch_id':batch})
    require(code >= 400, 'Other user could confirm import')
    code, _ = request('/rest/v1/rpc/register_statement_import', 'POST', token=a['token'], data={})
    require(code >= 400, 'Client could access trusted registration')
    evil = f"{a['id']}/test-direct-upload.csv"
    object_paths.add(evil)
    code, _ = request(f'/storage/v1/object/statements/{evil}', 'POST', token=a['token'], raw=b'not allowed')
    require(code >= 400, 'Client could write directly to original storage')
    def confirm():
        return request('/rest/v1/rpc/confirm_statement_import', 'POST', token=a['token'], data={'p_batch_id':batch})
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        results = list(pool.map(lambda _: confirm(), range(4)))
    require(all(code == 200 and data.get('imported_count') == 2 for code, data in results), 'Concurrent confirmation failed')
    require(sum(not data.get('already_confirmed') for _, data in results) == 1, 'Concurrent confirmation duplicated data')
    code, data = get(a, f'/rest/v1/transaction_details?select=id&account_id=eq.{a["account"]}')
    require(code == 200 and len(data) == 2, 'Wrong transaction count after confirmation')
    code, data = get(a, f'/rest/v1/account_balances?select=current_balance&id=eq.{a["account"]}')
    require(code == 200 and Decimal(data[0]['current_balance']) == Decimal('91.75'), 'Wrong resulting balance')
    code, repeat = invoke(a, a['account'], content, 'different-name.csv')
    require(code == 200 and repeat.get('duplicate') and repeat.get('id') == batch, 'Duplicate file not detected')
    bad = (header+'2026-11-11,expense,1.234,AMD,,Продукты,Local test\n').encode()
    code, invalid = invoke(a, a['account'], bad)
    require(code == 200 and invalid.get('status') == 'invalid', 'Invalid row not reported')
    code, invalid_batch = get(a, f'/rest/v1/import_batches?select=error_count,errors&id=eq.{invalid["id"]}')
    require(code == 200 and invalid_batch[0]['error_count'] == 1, 'Error report missing')
    code, _ = request('/rest/v1/rpc/confirm_statement_import', 'POST', token=a['token'], data={'p_batch_id':invalid['id']})
    require(code >= 400, 'Invalid import could be confirmed')
    code, retry = invoke(a, a['account'], bad)
    require(code == 200 and retry.get('status') == 'invalid' and retry.get('id') != invalid['id'], 'Invalid file could not be retried')
    code, _ = request('/rest/v1/rpc/cancel_statement_import', 'POST', token=b['token'], data={'p_batch_id':retry['id']})
    require(code >= 400, 'Other user could cancel import')
    code, cancelled = request('/rest/v1/rpc/cancel_statement_import', 'POST', token=a['token'], data={'p_batch_id':retry['id']})
    require(code == 200 and not cancelled.get('already_cancelled'), 'Could not cancel invalid import')
    code, _ = request('/rest/v1/rpc/confirm_statement_import', 'POST', token=a['token'], data={'p_batch_id':retry['id']})
    require(code >= 400, 'Cancelled import could be confirmed')
    code, _ = request('/rest/v1/rpc/cancel_statement_import', 'POST', token=a['token'], data={'p_batch_id':batch})
    require(code >= 400, 'Completed import could be cancelled')

    code, euro_account = request('/rest/v1/accounts?select=id', 'POST', token=a['token'], data={'name':'Euro fixture','account_type':'cash','currency':'EUR','initial_balance':'0.00'})
    require(code == 201, 'Could not create second account')
    mismatched = (header+'2026-11-08,expense,4.00,EUR,,Продукты,Currency retry\n').encode()
    code, bad_account = invoke(a, a['account'], mismatched)
    require(code == 200 and bad_account.get('status') == 'invalid', 'Missing account amount was accepted')
    code, fixed_account = invoke(a, euro_account[0]['id'], mismatched)
    require(code == 200 and fixed_account.get('status') == 'ready' and not fixed_account.get('duplicate'), 'Retry with correct account failed')
    code, _ = request('/rest/v1/rpc/cancel_statement_import', 'POST', token=a['token'], data={'p_batch_id':fixed_account['id']})
    require(code == 200, 'Could not cancel second-account fixture')
    parallel = (header+'2026-11-09,income,4.00,AMD,,Зарплата,Parallel upload\n').encode()
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        uploads = list(pool.map(lambda _: invoke(a, a['account'], parallel), range(4)))
    require(all(code == 200 for code, _ in uploads), 'Concurrent file preparation failed')
    require(len({data['id'] for _, data in uploads}) == 1, 'Concurrent upload created duplicate batches')
    require(sum(not data['duplicate'] for _, data in uploads) == 1, 'Concurrent upload did not identify one original')
    code, _ = request('/rest/v1/rpc/cancel_statement_import', 'POST', token=a['token'], data={'p_batch_id':uploads[0][1]['id']})
    require(code == 200, 'Could not cancel parallel upload fixture')
    code, _ = invoke(a, a['account'], b'x' * (1024 * 1024 + 1))
    require(code == 413, 'Oversized file was accepted')
    pending = (header+'2026-11-10,income,3.00,AMD,,Зарплата,Pending cancel\n').encode()
    code, pending_result = invoke(a, a['account'], pending)
    require(code == 200 and pending_result.get('status') == 'ready', 'Could not stage cancellable import')
    code, _ = request('/rest/v1/rpc/cancel_statement_import', 'POST', token=a['token'], data={'p_batch_id':pending_result['id']})
    require(code == 200, 'Could not cancel ready import')
    code, pending_retry = invoke(a, a['account'], pending)
    require(code == 200 and pending_retry.get('status') == 'ready' and not pending_retry.get('duplicate') and pending_retry.get('id') != pending_result['id'], 'Cancelled file could not be reprocessed')
    code, _ = request('/rest/v1/rpc/cancel_statement_import', 'POST', token=a['token'], data={'p_batch_id':pending_retry['id']})
    require(code == 200, 'Could not clean up prepared import')
    code, _ = invoke(a, b['account'], content+b'\n')
    require(code >= 400, 'Other user account accepted')
    code, _ = invoke(a, a['account'], b'%PDF-1.7 example')
    require(code in (400, 422), 'Unsupported PDF not detected')
    code, _ = invoke(a, ameria_id, b'PK\x03\x04 example')
    require(code == 422, 'Unsupported XLSX/ZIP not detected')
    code, _ = request('/functions/v1/import-statement', 'POST', data={'account_id':a['account'],'file_base64':''})
    require(code in (401,403), 'Unauthenticated import allowed')
    # Check duplicate review using the same REST API as the app.
    first = (header+'2026-11-01,expense,12.31,AMD,,Продукты,Unique duplicate api test\n').encode()
    code, batch_one = invoke(a, a['account'], first)
    require(code == 200 and batch_one.get('status') == 'ready', 'Could not prepare first duplicate fixture')
    code, _ = request('/rest/v1/rpc/confirm_statement_import', 'POST', token=a['token'], data={'p_batch_id':batch_one['id']})
    require(code == 200, 'Could not confirm first duplicate fixture')
    code, batch_two = invoke(a, a['account'], first+b'\n')
    require(code == 200 and batch_two.get('status') == 'ready', 'Could not prepare second duplicate fixture')
    code, rows = get(a, f'/rest/v1/import_item_details?select=id,candidate_count,duplicate_decision&batch_id=eq.{batch_two["id"]}')
    require(code == 200 and len(rows) == 1 and rows[0]['candidate_count'] == 1, 'REST duplicate candidates missing')
    item = rows[0]['id']
    code, candidates = get(a, f'/rest/v1/import_duplicate_candidates?select=item_id,candidate_type&batch_id=eq.{batch_two["id"]}')
    require(code == 200 and len(candidates) == 1, 'REST candidate list unavailable')
    code, _ = request('/rest/v1/rpc/confirm_statement_import', 'POST', token=a['token'], data={'p_batch_id':batch_two['id']})
    require(code >= 400, 'Unreviewed duplicate confirmed')
    code, _ = request('/rest/v1/rpc/resolve_import_duplicate', 'POST', token=a['token'], data={'p_item_id':item,'p_decision':'skip'})
    require(code in (200,204), 'REST duplicate decision failed')
    code, done = request('/rest/v1/rpc/confirm_statement_import', 'POST', token=a['token'], data={'p_batch_id':batch_two['id']})
    require(code == 200 and done.get('duplicate_count') == 1 and done.get('imported_count') == 0, 'REST duplicate confirmation incorrect')
    # Check a user rule and an operation-only correction through REST.
    code, bank = get(b, '/rest/v1/banks?select=id&code=eq.acba_am')
    code, acct = request('/rest/v1/accounts?select=id', 'POST', token=b['token'], data={'name':'Rule API fixture','account_type':'bank','bank_id':bank[0]['id'],'currency':'AMD','initial_balance':'1000.00'})
    require(code == 201, 'Rule fixture account creation failed')
    code, cats = get(b, '/rest/v1/categories?select=id,name&kind=eq.expense')
    categories = {x['name']:x['id'] for x in cats}
    code, _ = request('/rest/v1/category_rules', 'POST', token=b['token'], data={'kind':'expense','match_type':'merchant_contains','pattern':'Synthetic merchant','category_id':categories['Рестораны'],'priority':100})
    require(code in (200,201,204), 'REST rule creation failed')
    raw = (root/'supabase/tests/fixtures/acba_synthetic.xlsx').read_bytes()
    code, rule_batch = invoke(b, acct[0]['id'], raw, 'fixture.xlsx')
    require(code == 200 and rule_batch.get('status') == 'ready', 'Rule fixture import failed')
    code, rows = get(b, f'/rest/v1/import_item_details?select=id,row_number,category_id,categorization_source&batch_id=eq.{rule_batch["id"]}&order=row_number')
    require(code == 200 and rows[1]['category_id'] == categories['Рестораны'] and rows[1]['categorization_source'] == 'rule', 'REST rule categorization failed')
    code, _ = request('/rest/v1/rpc/confirm_statement_import', 'POST', token=b['token'], data={'p_batch_id':rule_batch['id']})
    require(code == 200, 'Could not confirm rule fixture')
    code, tx = get(b, f'/rest/v1/transaction_details?select=id,raw_description&account_id=eq.{acct[0]["id"]}')
    chosen = next(x for x in tx if x['raw_description'] == 'Synthetic purchase · Synthetic merchant')
    code, _ = request(f'/rest/v1/transactions?id=eq.{chosen["id"]}', 'PATCH', token=b['token'], data={'category_id':categories['Покупки']})
    require(code in (200,204), 'Manual correction failed')
    code, memory = get(b, '/rest/v1/category_feedback?select=category_id,merchant_key')
    require(code == 200 and len(memory) == 0, 'Manual correction unexpectedly created a rule')
    print('Local REST API: duplicate review, user rules, categorization and operation-only corrections passed.')
    print('Local import: upload, exact original, private storage, RLS, validation, duplicate and concurrent confirmation passed.')
finally:
    if object_paths:
        code, _ = request('/storage/v1/object/statements', 'DELETE', admin=True, data={'prefixes':sorted(object_paths)})
        if code not in (200, 204):
            print('Test object cleanup did not complete; paths belong only to test users.')
    subprocess.run(['docker','exec','supabase_db_Cash-Radar','psql','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1','-c',"delete from auth.users where email in ("+','.join("'"+e+"'" for e in emails)+");"], capture_output=True, check=True)
