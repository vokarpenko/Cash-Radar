\set ON_ERROR_STOP on
begin;
insert into auth.users(id,email,aud,role) values ('8a000000-0000-4000-8000-000000000001','routing@example.test','authenticated','authenticated');
insert into public.accounts(id,user_id,name,account_type,currency,bank_id,statement_last4)
select '8a000000-0000-4000-8000-000000000011','8a000000-0000-4000-8000-000000000001','Synthetic account','bank','AMD',b.id,'9100' from public.banks b where b.code='ameria_am';
insert into public.accounts(id,user_id,name,account_type,currency,bank_id,statement_last4)
select '8a000000-0000-4000-8000-000000000012','8a000000-0000-4000-8000-000000000001','Synthetic card','card','AMD',b.id,'0141' from public.banks b where b.code='ameria_am';
do $$
declare u uuid:='8a000000-0000-4000-8000-000000000001'; a uuid:='8a000000-0000-4000-8000-000000000011'; b uuid:='8a000000-0000-4000-8000-000000000012'; l uuid:=gen_random_uuid(); other uuid:=gen_random_uuid();
begin
 begin update public.accounts set statement_last4='wrong' where id=a; raise exception 'Invalid digits accepted'; exception when check_violation then null; end;
 if public.gmail_claim_attachment(u,b,'message_a','part_1',l)<>'claimed' then raise exception 'Initial claim failed'; end if;
 if public.gmail_claim_attachment(u,a,'message_a','part_1',other)<>'wrong_account' then raise exception 'Active claim moved'; end if;
 if not public.gmail_finish_attachment(u,'message_a','part_1',l,null,'ameria_format_unsupported') then raise exception 'Failure not recorded'; end if;
 update public.gmail_import_jobs set updated_at=now()-interval '2 minutes' where user_id=u and message_id='message_a';
 if public.gmail_claim_attachment(u,a,'message_a','part_1',other)<>'claimed' then raise exception 'Failed claim not corrected'; end if;
 if (select account_id from public.gmail_import_jobs where user_id=u and message_id='message_a')<>a then raise exception 'Account not updated'; end if;
end $$;
rollback;
