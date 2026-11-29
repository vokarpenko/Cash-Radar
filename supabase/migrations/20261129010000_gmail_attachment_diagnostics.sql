-- Only the file name, not the message body, is retained for owner diagnostics.
alter table public.gmail_import_jobs add column filename text
  check (filename is null or length(filename) between 1 and 160);
grant select (filename) on public.gmail_import_jobs to authenticated;

create function public.gmail_claim_attachment_named(
  p_user uuid,p_account uuid,p_message text,p_attachment text,p_lease uuid,p_filename text
) returns text language plpgsql security definer set search_path='' as $$
declare v_status text;
begin
 if p_filename is null or length(p_filename) not between 1 and 160
    or p_filename ~ '[[:cntrl:]]' or position('/' in p_filename)>0
    or position(chr(92) in p_filename)>0 then
   raise exception 'Invalid attachment filename' using errcode='22023';
 end if;
 v_status:=public.gmail_claim_attachment(p_user,p_account,p_message,p_attachment,p_lease);
 if v_status='claimed' then
   update public.gmail_import_jobs set filename=p_filename
   where user_id=p_user and message_id=p_message and attachment_id=p_attachment and lease_token=p_lease;
 end if;
 return v_status;
end;
$$;
revoke all on function public.gmail_claim_attachment_named(uuid,uuid,text,text,uuid,text) from public,anon,authenticated;
grant execute on function public.gmail_claim_attachment_named(uuid,uuid,text,text,uuid,text) to service_role;
