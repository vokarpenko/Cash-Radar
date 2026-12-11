"""Exercise the migration and synthetic historical data in a rolled-back local transaction."""
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[2]
migration = (root / 'supabase/migrations/20261212020000_cash_withdrawal_category.sql').read_text()
fixture = (root / 'supabase/tests/cash_withdrawal_category.sql.fixture').read_text()
marker = '-- APPLY_MIGRATION'
if fixture.count(marker) != 1:
    raise SystemExit('Missing unique migration marker')
# The ordinary CI database already has the migration. Remove just the objects
# it creates inside the fixture transaction so synthetic historical rows are
# inserted before the migration runs. ROLLBACK restores the original schema.
preamble = '''
drop trigger if exists zz_categorize_cash_withdrawal on public.import_items;
drop trigger if exists zz_create_cash_withdrawal_category on auth.users;
drop function if exists private.categorize_cash_withdrawal();
drop function if exists private.is_cash_withdrawal(text,text);
drop function if exists private.create_cash_withdrawal_category();
'''
fixture = fixture.replace('begin;', 'begin;\n' + preamble, 1)
subprocess.run(
    ['docker', 'exec', '-i', 'supabase_db_Cash-Radar', 'psql', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1'],
    input=fixture.replace(marker, migration), text=True, check=True,
)
