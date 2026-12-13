begin;
alter table atg_private.calendar_subscriptions add column if not exists linked_at timestamptz;
alter table atg_private.calendar_subscriptions add column if not exists token_value text;
create table if not exists atg_private.calendar_prompt_preferences(member_id uuid primary key references atg_private.members(id),dismissed boolean not null default false,updated_at timestamptz not null default now());
alter table atg_private.calendar_prompt_preferences enable row level security;
revoke all on atg_private.calendar_prompt_preferences from public,anon,authenticated;
create or replace function public.atg_calendar_prompt_preference(action_input text default 'get') returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();suppressed boolean;begin
if me is null then raise exception 'Member access required';end if;
if action_input in('dismiss','reset')then insert into atg_private.calendar_prompt_preferences(member_id,dismissed)values(me,action_input='dismiss')on conflict(member_id)do update set dismissed=excluded.dismissed,updated_at=now();elsif action_input<>'get'then raise exception 'Invalid reminder action';end if;
select dismissed into suppressed from atg_private.calendar_prompt_preferences where member_id=me;return jsonb_build_object('dismissed',coalesce(suppressed,false));end $$;
revoke all on function public.atg_calendar_prompt_preference(text)from public,anon,authenticated;
grant execute on function public.atg_calendar_prompt_preference(text)to authenticated;
create or replace function public.atg_calendar_subscription(action_input text default 'status') returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();new_token text;r atg_private.calendar_subscriptions%rowtype;begin
if me is null then raise exception 'Member access required';end if;
select * into r from atg_private.calendar_subscriptions where member_id=me;
if action_input='status' or(action_input='create'and r.revoked_at is null and r.token_value is not null)then return jsonb_build_object('enabled',r.member_id is not null and r.revoked_at is null,'linked',coalesce(r.revoked_at is null and r.linked_at is not null,false),'created_at',r.created_at,'token',case when r.revoked_at is null then r.token_value end);
elsif action_input='confirm_link'then update atg_private.calendar_subscriptions set linked_at=now() where member_id=me and revoked_at is null;if not found then raise exception 'Create your private calendar link first';end if;return jsonb_build_object('enabled',true,'linked',true);
elsif action_input in('create','rotate')then
new_token:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');insert into atg_private.calendar_subscriptions(member_id,token_hash,token_value)values(me,encode(sha256(convert_to(new_token,'UTF8')),'hex'),new_token)on conflict(member_id)do update set token_hash=excluded.token_hash,token_value=excluded.token_value,created_at=now(),revoked_at=null,linked_at=null;insert into atg_private.audit_log(actor_id,action,subject_id,details)values(me,'calendar.subscription.'||action_input,me,'{}'::jsonb);return jsonb_build_object('enabled',true,'linked',false,'token',new_token);
elsif action_input='revoke'then update atg_private.calendar_subscriptions set revoked_at=now(),linked_at=null where member_id=me;insert into atg_private.audit_log(actor_id,action,subject_id,details)values(me,'calendar.subscription.revoked',me,'{}'::jsonb);return jsonb_build_object('enabled',false,'linked',false);
else raise exception 'Invalid subscription action';end if;end $$;
revoke all on function public.atg_calendar_subscription(text)from public,anon;
grant execute on function public.atg_calendar_subscription(text)to authenticated;
notify pgrst,'reload schema';
commit;
