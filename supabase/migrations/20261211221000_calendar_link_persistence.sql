begin;
alter table atg_private.calendar_subscriptions add column if not exists token_value text;
create or replace function public.atg_calendar_subscription(action_input text default 'status') returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();token_value text;r atg_private.calendar_subscriptions%rowtype;begin
if me is null then raise exception 'Member access required';end if;
if action_input='status' then select * into r from atg_private.calendar_subscriptions where member_id=me;return jsonb_build_object('enabled',found and r.revoked_at is null,'created_at',r.created_at,'token',case when r.revoked_at is null then r.token_value else null end);
elsif action_input in ('create','rotate') then
token_value:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
insert into atg_private.calendar_subscriptions(member_id,token_hash,token_value) values(me,encode(sha256(convert_to(token_value,'UTF8')),'hex'),token_value) on conflict(member_id) do update set token_hash=excluded.token_hash,token_value=excluded.token_value,created_at=now(),revoked_at=null;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'calendar.subscription.'||action_input,me,'{}'::jsonb);
return jsonb_build_object('enabled',true,'token',token_value);
elsif action_input='revoke' then update atg_private.calendar_subscriptions set revoked_at=now() where member_id=me;insert into atg_private.audit_log(actor_id,action,subject_id,details) values(me,'calendar.subscription.revoked',me,'{}'::jsonb);return jsonb_build_object('enabled',false);
else raise exception 'Invalid subscription action';end if;end $$;
create or replace function public.atg_calendar_feed(token_input text) returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid;items jsonb;begin
if token_input !~ '^[a-f0-9]{64}$' then raise exception 'Calendar link is unavailable';end if;
select s.member_id into me from atg_private.calendar_subscriptions s join atg_private.members m on m.id=s.member_id and m.active where s.revoked_at is null and s.token_hash=encode(sha256(convert_to(token_input,'UTF8')),'hex');if me is null then raise exception 'Calendar link is unavailable';end if;
update atg_private.calendar_subscriptions set token_value=token_input where member_id=me and token_value is null;
select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'event_type',e.event_type,'starts_at',e.starts_at,'ends_at',e.ends_at,'location',e.location,'updated_at',e.updated_at,'cancelled_at',e.cancelled_at,'pitch_title',p.title,'ticker',p.ticker,'exchange',p.exchange) order by e.starts_at),'[]'::jsonb) into items from atg_private.events e left join atg_private.pitches p on p.id=e.pitch_id where e.starts_at>=now()-interval '90 days' and e.starts_at<now()+interval '400 days' and atg_private.calendar_event_visible(me,e.id);
return jsonb_build_object('events',items);end $$;

notify pgrst,'reload schema';
commit;
