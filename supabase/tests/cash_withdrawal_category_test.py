"""Exercise the migration and synthetic historical data in a rolled-back local transaction."""
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[2]
migration = (root / 'supabase/migrations/20261212020000_cash_withdrawal_category.sql').read_text()
fixture = (root / 'supabase/tests/cash_withdrawal_category.sql').read_text()
marker = '-- APPLY_MIGRATION'
if fixture.count(marker) != 1:
    raise SystemExit('Missing unique migration marker')
subprocess.run(
    ['docker', 'exec', '-i', 'supabase_db_Cash-Radar', 'psql', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1'],
    input=fixture.replace(marker, migration), text=True, check=True,
)
