-- Run after the general categorizer, including on preview refresh.
create function private.categorize_sber_own_transfer() returns trigger
language plpgsql security definer set search_path='' as $$
declare target uuid;
begin
 if (tg_op='UPDATE' and old.categorization_source='manual')
    or not (coalesce(new.raw_data->>'statement_kind','')='deposit'
      or coalesce(new.raw_description,'') ~* 'SBERBANK[[:space:]]+ONL@IN[[:space:]]+(VKLAD[[:space:]]*-[[:space:]]*KARTA|KARTA[[:space:]]*-[[:space:]]*VKLAD)([^[:alnum:]]|$)') then
  return new;
 end if;
 select c.id into target
 from public.import_batches b join public.banks bank on bank.id=b.bank_id
 join public.categories c on c.user_id=b.user_id and c.kind=new.transaction_type and c.is_internal_transfer
 where b.id=new.batch_id and b.user_id=new.user_id and b.format='sber_pdf_v1' and bank.code='sber_ru'
 order by c.created_at,c.id limit 1;
 if target is not null then
  new.category_id:=target;
  new.categorization_source:='bank';
 end if;
 return new;
end;
$$;
revoke all on function private.categorize_sber_own_transfer() from public,anon,authenticated;
create trigger zz_categorize_sber_own_transfer before insert or update of raw_data on public.import_items
 for each row execute function private.categorize_sber_own_transfer();
