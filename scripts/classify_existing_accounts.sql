\set ON_ERROR_STOP on
-- Usage: psql "$DATABASE_URL" -v owner_id='USER_UUID' -f scripts/classify_existing_accounts.sql
-- Preview only by default. Add -v apply=true to perform the update after review.
\if :{?owner_id}
\else
  \echo 'Provide owner_id as a UUID with -v owner_id=...'
  \quit 1
\endif
\if :{?apply}
\else
  \set apply false
\endif
begin;
select set_config('cashradar.target_owner', :'owner_id', true);
create temporary table account_classification_targets (
 name text not null, bank_code text not null, currency text not null, desired_type text not null,
 primary key(name,bank_code,currency)
) on commit drop;
insert into account_classification_targets values
 ('Ameria счет','ameria_am','AMD','bank'),
 ('ACBA Arca 9890','acba_am','AMD','card'),
 ('Райфайзен Mir 2314','raiffeisen_ru','RUB','card'),
 ('Сбербанк счет 14%','sber_ru','RUB','bank'),
 ('Сбербанк Mastercard 4163','sber_ru','RUB','card'),
 ('ACBA Visa 2428','acba_am','AMD','card'),
 ('Ameria Mastercard 0141','ameria_am','AMD','card'),
 ('Альфа Visa 7370','alfa_ru','RUB','card');
-- Refuse partial changes, duplicate names, foreign owners and unexpected types.
do $$ begin
 if exists (
  select 1 from account_classification_targets x
  left join public.banks b on b.code=x.bank_code
  left join public.accounts a on a.user_id=current_setting('cashradar.target_owner')::uuid
    and a.name=x.name and a.currency=x.currency and a.bank_id=b.id
  group by x.name,x.bank_code,x.currency
  having count(a.id)<>1 or bool_or(a.account_type not in ('bank','card'))
 ) then raise exception 'Expected exactly one matching account per target; nothing changed'; end if;
end $$;
select a.id,a.name,b.name as bank,a.currency,a.account_type as current_type,x.desired_type
from account_classification_targets x join public.banks b on b.code=x.bank_code
join public.accounts a on a.bank_id=b.id and a.name=x.name and a.currency=x.currency
 and a.user_id=current_setting('cashradar.target_owner')::uuid
order by a.name;
\if :apply
update public.accounts a set account_type=x.desired_type
from account_classification_targets x, public.banks b
where b.code=x.bank_code and a.bank_id=b.id and a.name=x.name and a.currency=x.currency
 and a.user_id=current_setting('cashradar.target_owner')::uuid
 and a.account_type is distinct from x.desired_type;
commit;
\echo 'Classification applied.'
\else
rollback;
\echo 'Preview only; no accounts changed. Use -v apply=true after reviewing.'
\endif
