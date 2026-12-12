create or replace function public.ai_pause_model(p_model text) returns void language plpgsql security definer set search_path='' as $$
begin
 update private.ai_model_quotas set cooldown_until=greatest(cooldown_until,clock_timestamp()+interval '1 minute') where model=p_model;
 if not found then raise exception 'Invalid model'; end if;
end; $$;

update private.ai_model_quotas set cooldown_until=clock_timestamp()+interval '1 minute'
where cooldown_until>clock_timestamp()+interval '1 minute';
