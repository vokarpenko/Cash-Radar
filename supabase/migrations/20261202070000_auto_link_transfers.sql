-- Record automatic links so an explicit unlink prevents their recreation.
alter table public.transfer_groups add column automatic boolean not null default false;
create table private.auto_transfer_exclusions (
 user_id uuid not null references auth.users(id) on delete cascade,
 debit_id uuid not null,
 credit_id uuid not null,
 primary key (user_id,debit_id,credit_id),
 foreign key (user_id,debit_id) references public.transactions(user_id,id) on delete cascade,
 foreign key (user_id,credit_id) references public.transactions(user_id,id) on delete cascade
);
revoke all on private.auto_transfer_exclusions from public,anon,authenticated;

create function private.auto_link_transfers(p_user uuid) returns integer
language plpgsql security definer set search_path='' as $$
declare candidate record; linked integer:=0; group_id uuid;
begin
 if p_user is null or p_user is distinct from (select auth.uid()) then raise exception 'Authentication required' using errcode='42501'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('auto-transfer:'||p_user::text,0));
 for candidate in
  with pairs as materialized (
   select d.id debit_id,c.id credit_id,d.updated_at debit_version,c.updated_at credit_version
   from public.transactions d
   join public.transactions c on c.user_id=d.user_id and c.transaction_type='income' and c.status='confirmed'
     and c.account_id<>d.account_id and c.transaction_date=d.transaction_date
     and c.account_currency=d.account_currency and c.account_amount=d.account_amount
   join public.categories dc on dc.id=d.category_id and dc.user_id=d.user_id
   join public.categories cc on cc.id=c.category_id and cc.user_id=c.user_id
   join public.accounts da on da.id=d.account_id and da.user_id=d.user_id
   join public.accounts ca on ca.id=c.account_id and ca.user_id=c.user_id
   left join public.banks db on db.id=da.bank_id
   left join public.banks cb on cb.id=ca.bank_id
   left join public.import_batches di on di.id=d.import_batch_id and di.user_id=d.user_id
   left join public.import_batches ci on ci.id=c.import_batch_id and ci.user_id=c.user_id
   where d.user_id=p_user and d.transaction_type='expense' and d.status='confirmed'
     and (
       (dc.is_internal_transfer and cc.is_internal_transfer)
       or (db.code='sber_ru' and cb.code='sber_ru' and di.format='sber_pdf_v1' and ci.format='sber_pdf_v1'
         and ((d.raw_description ilike '%SBERBANK ONL@IN KARTA-VKLAD%' and btrim(c.raw_description) ilike 'Зачисление%')
           or (c.raw_description ilike '%SBERBANK ONL@IN VKLAD-KARTA%' and btrim(d.raw_description) ilike 'Списание%')))
     )
     and not exists(select 1 from public.transfer_groups g where g.user_id=p_user and (d.id in(g.debit_id,g.credit_id,g.fee_id) or c.id in(g.debit_id,g.credit_id,g.fee_id)))
     and not exists(select 1 from private.auto_transfer_exclusions x where x.user_id=p_user and x.debit_id=d.id and x.credit_id=c.id)
     and not exists(select 1 from public.transfer_rejections r where r.user_id=p_user and r.debit_id=d.id and r.credit_id=c.id and r.signature=md5((to_jsonb(d)-'updated_at'-'created_at')::text||':'||(to_jsonb(c)-'updated_at'-'created_at')::text))
  ), unique_pairs as (
   select *,count(*) over(partition by debit_id) debit_matches,count(*) over(partition by credit_id) credit_matches from pairs
  )
  select * from unique_pairs where debit_matches=1 and credit_matches=1 order by debit_id,credit_id
 loop
  begin
   group_id:=public.confirm_transfer(candidate.debit_id,candidate.credit_id,null,candidate.debit_version,candidate.credit_version,null);
   update public.transfer_groups set automatic=true where id=group_id and user_id=p_user;
   linked:=linked+1;
  exception when unique_violation or serialization_failure then
   -- Another request changed a posting or paired it while we were matching.
   continue;
  end;
 end loop;
 return linked;
end $$;
revoke all on function private.auto_link_transfers(uuid) from public,anon,authenticated;

create function public.auto_link_transfers() returns integer
language plpgsql security definer set search_path='' as $$
begin
 return private.auto_link_transfers((select auth.uid()));
end $$;
revoke all on function public.auto_link_transfers() from public,anon;
grant execute on function public.auto_link_transfers() to authenticated;

create or replace function public.unlink_transfer(p_id uuid) returns void
language plpgsql security definer set search_path='' as $$
declare item public.transfer_groups%rowtype;
begin
 select * into item from public.transfer_groups where id=p_id and user_id=(select auth.uid()) for update;
 if not found then raise exception 'Transfer unavailable' using errcode='42501'; end if;
 if item.automatic then
  insert into private.auto_transfer_exclusions(user_id,debit_id,credit_id) values(item.user_id,item.debit_id,item.credit_id) on conflict do nothing;
 end if;
 delete from public.transfer_groups where id=item.id and user_id=item.user_id;
end $$;

create or replace function public.confirm_statement_import(p_batch_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare n integer; result jsonb;
begin
 if (select auth.uid()) is null then raise exception 'Authentication required' using errcode='42501'; end if;
 n:=private.refresh_statement_categories((select auth.uid()),p_batch_id);
 if n>0 then return jsonb_build_object('review_required',true,'changed_count',n); end if;
 result:=public.confirm_statement_import_unchecked(p_batch_id);
 perform private.auto_link_transfers((select auth.uid()));
 return result;
end $$;
