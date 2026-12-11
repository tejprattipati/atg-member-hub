begin;
alter table atg_private.attendance add column if not exists sector_head_at_event boolean not null default false;
alter table atg_private.manual_strikes add column if not exists source_kind text not null default 'manual',add column if not exists source_id uuid,add column if not exists voided_at timestamptz,add column if not exists voided_by uuid references atg_private.members(id),add column if not exists void_reason text;
create unique index if not exists atg_strike_source on atg_private.manual_strikes(source_kind,source_id,category) where source_id is not null;
create table if not exists atg_private.discipline_cases(id uuid primary key default gen_random_uuid(),member_id uuid not null references atg_private.members(id),semester text not null,category text not null check(category in ('membership','sector_head')),trigger_count int not null,record_snapshot jsonb,restored_at timestamptz,status text not null default 'pending' check(status in ('pending','retained','removed','withdrawn')),opened_at timestamptz not null default now(),decided_at timestamptz,decided_by uuid references atg_private.members(id),decision_note text);
do $$ declare c record;begin for c in select conname from pg_constraint where conrelid='atg_private.discipline_cases'::regclass and contype='u' loop execute format('alter table atg_private.discipline_cases drop constraint %I',c.conname);end loop;end $$;
create unique index if not exists atg_one_pending_review on atg_private.discipline_cases(member_id,semester,category) where status='pending';
alter table atg_private.discipline_cases enable row level security;
revoke all on atg_private.discipline_cases from public,anon,authenticated;
create table if not exists atg_private.education_managers(member_id uuid primary key references atg_private.members(id));
insert into atg_private.education_managers(member_id) select id from atg_private.members where active and full_name in ('Tej Prattipati','Chris Louie') and board_member on conflict do nothing;
alter table atg_private.education_managers enable row level security;
revoke all on atg_private.education_managers from public,anon,authenticated;

create or replace function atg_private.is_org_manager() returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from atg_private.members where id=atg_private.current_member_id() and role in ('President','VP Internal Relations'))$$;
create or replace function atg_private.is_education_manager() returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from atg_private.education_managers where member_id=atg_private.current_member_id())$$;
revoke all on function atg_private.is_org_manager(),atg_private.is_education_manager() from public,anon,authenticated;

create or replace function atg_private.absence_strikes(member_input uuid,semester_input text) returns table(id uuid,category text,reason text,recorded_at timestamptz,source_kind text,voided_at timestamptz) language sql stable security definer set search_path='' as $$
with recorded as(select e.id,e.title,e.starts_at,e.event_type,a.status,a.notice_given,coalesce(a.own_pitch,r.own_pitch) own_pitch,case when a.sector_head_at_event then 'sector_heads' else r.bucket end as bucket,atg_private.standing_for(member_input,semester_input) standing,
count(*) filter(where a.status='excused') over(order by e.starts_at,e.id) exc,
count(*) filter(where a.status='unexcused') over(order by e.starts_at,e.id) unexc,
count(*) filter(where a.status='excused' and e.event_type='general' and (a.sector_head_at_event or r.bucket='sector_heads')) over(order by e.starts_at,e.id) head_exc
from atg_private.attendance a join atg_private.events e on e.id=a.event_id join lateral atg_private.session_roster(e.id) r on r.member_id=a.member_id where a.member_id=member_input and e.semester=semester_input and e.starts_at<=now() and a.status in ('present','excused','unexcused'))
select id,'membership'::text,case when standing='freshman' and own_pitch and notice_given is false then 'Missed own pitch without notice: ' else 'Absence allowance exceeded: ' end||title,starts_at,'attendance'::text,null::timestamptz from recorded where status<>'present' and ((standing='freshman' and own_pitch and notice_given is false) or (status='excused' and exc>2) or (status='unexcused' and unexc>case when standing='sophomore' then 3 else 2 end))
union all select id,'sector_head','General-meeting absence: '||title,starts_at,'attendance',null from recorded where status<>'present' and event_type='general' and bucket='sector_heads' and (notice_given is false or (status='excused' and head_exc>2))
$$;
revoke all on function atg_private.absence_strikes(uuid,text) from public,anon,authenticated;

create or replace function atg_private.strike_history(member_input uuid,semester_input text) returns jsonb language sql stable security definer set search_path='' as $$
select coalesce(jsonb_agg(to_jsonb(q) order by q.recorded_at desc),'[]'::jsonb) from(select * from atg_private.absence_strikes(member_input,semester_input) union all select s.id,s.category,s.reason,s.recorded_at,s.source_kind,s.voided_at from atg_private.manual_strikes s where s.member_id=member_input and s.semester=semester_input) q
$$;
revoke all on function atg_private.strike_history(uuid,text) from public,anon,authenticated;

create or replace function atg_private.attendance_policy(member_input uuid,semester_input text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare standing text:=atg_private.standing_for(member_input,semester_input);r record;exc int:=0;unexc int:=0;strikes int:=0;head_exc int:=0;head_strikes int:=0;unexc_limit int:=case when standing='sophomore' then 3 else 2 end;
begin
 if standing is null or standing not in ('freshman','sophomore') then return jsonb_build_object('tracked',false);end if;
 for r in select a.status,a.notice_given,e.event_type,coalesce(a.own_pitch,roster.own_pitch) as own_pitch,case when a.sector_head_at_event then 'sector_heads' else roster.bucket end as bucket from atg_private.attendance a join atg_private.events e on e.id=a.event_id join lateral atg_private.session_roster(e.id) roster on roster.member_id=a.member_id where a.member_id=member_input and e.semester=semester_input and e.starts_at<=now() and a.status in ('present','excused','unexcused') order by e.starts_at,e.id loop
 if r.status='present' then continue;end if;
 if r.status='excused' then exc:=exc+1;else unexc:=unexc+1;end if;
 if (standing='freshman' and r.own_pitch and r.notice_given is false) or (r.status='excused' and exc>2) or (r.status='unexcused' and unexc>unexc_limit) then strikes:=strikes+1;end if;
 if r.bucket='sector_heads' and r.event_type='general' then
 if r.status='excused' then head_exc:=head_exc+1;end if;
 if (r.notice_given is false) or (r.status='excused' and head_exc>2) then head_strikes:=head_strikes+1;end if;
 end if;
 end loop;
 select strikes+count(*) filter(where category='membership'),head_strikes+count(*) filter(where category='sector_head') into strikes,head_strikes from atg_private.manual_strikes where member_id=member_input and semester=semester_input and voided_at is null;
 return jsonb_build_object('tracked',true,'excused_limit',2,'unexcused_limit',unexc_limit,'excused_absences',exc,'unexcused_absences',unexc,'membership_strikes',strikes,'sector_head_strikes',head_strikes,'membership_review_required',strikes>=3,'sector_head_review_required',head_strikes>=2);
end $$;

create or replace function atg_private.refresh_discipline_cases(semester_input text) returns void language plpgsql security definer set search_path='' as $$
declare m record;p jsonb;c text;n int;begin
 for m in select id from atg_private.members where active and atg_private.standing_for(id,semester_input) in ('freshman','sophomore') loop
 p:=atg_private.attendance_policy(m.id,semester_input);
 foreach c in array array['membership','sector_head'] loop
 n:=coalesce((p->>(c||'_strikes'))::int,0);
 update atg_private.discipline_cases set status='withdrawn',decided_at=now(),decision_note='Attendance or strike record corrected.' where member_id=m.id and semester=semester_input and category=c and status='pending' and n<case when c='membership' then 3 else 2 end;
 if n>=(case when c='membership' then 3 else 2 end) and not exists(select 1 from atg_private.discipline_cases where member_id=m.id and semester=semester_input and category=c and (status='pending' or (status='removed' and restored_at is null))) and not exists(select 1 from atg_private.discipline_cases where member_id=m.id and semester=semester_input and category=c and trigger_count>=n and (status='retained' or (status='removed' and restored_at is not null))) then
 insert into atg_private.discipline_cases(member_id,semester,category,trigger_count) values(m.id,semester_input,c,n) on conflict do nothing;
 end if;
 end loop;end loop;
end $$;
revoke all on function atg_private.refresh_discipline_cases(text) from public,anon,authenticated;

create or replace function public.atg_discipline_workspace(semester_input text) returns jsonb language plpgsql security definer set search_path='' as $$
declare people jsonb;cases jsonb;begin perform atg_private.require_board();perform atg_private.refresh_discipline_cases(semester_input);
select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'full_name',m.full_name,'role',m.role,'class_year',m.class_year,'photo_url',m.photo_url,'active',m.active,'policy',case when m.active then atg_private.attendance_policy(m.id,semester_input) else (select record_snapshot->'policy' from atg_private.discipline_cases where member_id=m.id and semester=semester_input and record_snapshot is not null order by decided_at desc limit 1) end,'history',case when m.active then atg_private.strike_history(m.id,semester_input) else coalesce((select record_snapshot->'history' from atg_private.discipline_cases where member_id=m.id and semester=semester_input and record_snapshot is not null order by decided_at desc limit 1),'[]'::jsonb) end) order by m.full_name),'[]'::jsonb) into people from atg_private.members m where (m.active and atg_private.standing_for(m.id,semester_input) in ('freshman','sophomore')) or exists(select 1 from atg_private.discipline_cases where member_id=m.id and semester=semester_input);
select coalesce(jsonb_agg(to_jsonb(q) order by q.opened_at desc),'[]'::jsonb) into cases from(select c.*,m.full_name,m.role,coalesce(a.full_name,'System') as decided_by_name from atg_private.discipline_cases c join atg_private.members m on m.id=c.member_id left join atg_private.members a on a.id=c.decided_by where c.semester=semester_input) q;
return jsonb_build_object('members',people,'cases',cases);end $$;

create or replace function public.atg_add_participation_strike(member_input uuid,semester_input text,category_input text,reason_input text) returns uuid language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.require_board();result_id uuid;begin
if atg_private.standing_for(member_input,semester_input) not in ('freshman','sophomore') or atg_private.standing_for(member_input,semester_input) is null then raise exception 'Only freshmen and sophomores are tracked';end if;
if category_input not in ('membership','sector_head') or length(trim(coalesce(reason_input,''))) not between 5 and 2000 then raise exception 'Choose a category and include a reason';end if;
if category_input='sector_head' and not exists(select 1 from atg_private.members m where m.id=member_input and (m.sector_head or exists(select 1 from atg_private.pitch_team_members t join atg_private.pitches p on p.id=t.pitch_id where t.member_id=m.id and t.team_role='sector_head' and p.semester=semester_input))) then raise exception 'This member is not a sector head';end if;
insert into atg_private.manual_strikes(member_id,semester,category,reason,recorded_by) values(member_input,semester_input,category_input,trim(reason_input),actor) returning id into result_id;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'strike.recorded',member_input,jsonb_build_object('strike_id',result_id,'category',category_input,'reason',trim(reason_input)));
perform atg_private.refresh_discipline_cases(semester_input);return result_id;end $$;

create or replace function public.atg_void_strike(strike_input uuid,reason_input text) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.require_board();r atg_private.manual_strikes%rowtype;begin
if length(trim(coalesce(reason_input,''))) not between 5 and 2000 then raise exception 'Include a correction reason';end if;
select * into r from atg_private.manual_strikes where id=strike_input for update;if not found or r.voided_at is not null then raise exception 'Strike unavailable';end if;
update atg_private.manual_strikes set voided_at=now(),voided_by=actor,void_reason=trim(reason_input) where id=strike_input;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'strike.voided',r.member_id,jsonb_build_object('strike_id',r.id,'reason',trim(reason_input)));perform atg_private.refresh_discipline_cases(r.semester);end $$;

create or replace function public.atg_decide_discipline(case_input uuid,decision_input text,reason_input text) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.require_board();c atg_private.discipline_cases%rowtype;m atg_private.members%rowtype;p jsonb;n int;begin
if decision_input not in ('retained','removed') or length(trim(coalesce(reason_input,''))) not between 5 and 2000 then raise exception 'Choose a decision and include its reason';end if;
select * into c from atg_private.discipline_cases where id=case_input for update;if not found or c.status<>'pending' then raise exception 'Review is no longer pending';end if;
select * into m from atg_private.members where id=c.member_id for update;
if m.id=actor or m.role='President' or (m.board_member and not atg_private.is_org_manager()) then raise exception 'This member requires an organization administrator';end if;
p:=atg_private.attendance_policy(m.id,c.semester);n:=coalesce((p->>(c.category||'_strikes'))::int,0);if n<(case when c.category='membership' then 3 else 2 end) then raise exception 'The strike threshold is no longer met';end if;
update atg_private.discipline_cases set record_snapshot=jsonb_build_object('policy',p,'history',atg_private.strike_history(m.id,c.semester)) where id=c.id;
if decision_input='removed' then
 if c.category='membership' then update atg_private.members set active=false where id=m.id;
 else
 update atg_private.members set sector_head=false,role=case when role like '% Sector Head' then 'Member' else role end where id=m.id;
 update atg_private.member_terms set sector_head=false where member_id=m.id and semester=c.semester;
 update atg_private.pitch_team_members t set team_role='member' from atg_private.pitches p2 where t.pitch_id=p2.id and t.member_id=m.id and p2.semester=c.semester and t.team_role='sector_head';
 delete from atg_private.desk_material_editors where member_id=m.id;
 end if;
end if;
update atg_private.discipline_cases set status=decision_input,decided_at=now(),decided_by=actor,decision_note=trim(reason_input) where id=c.id;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'discipline.decided',m.id,jsonb_build_object('case_id',c.id,'category',c.category,'decision',decision_input,'reason',trim(reason_input)));
end $$;

create or replace function public.atg_my_strike_history(semester_input text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();begin if me is null then raise exception 'Member access required';end if;return atg_private.strike_history(me,semester_input);end $$;

create or replace function public.atg_role_workspace() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r jsonb;begin if not atg_private.is_org_manager() then raise exception 'President or VP Internal Relations access required';end if;
select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'full_name',m.full_name,'role',m.role,'class_year',m.class_year,'board_member',m.board_member,'sector_head',m.sector_head,'active',m.active,'photo_url',m.photo_url) order by m.active desc,m.full_name),'[]'::jsonb) into r from atg_private.members m where m.class_year between 2027 and 2030;return r;end $$;

create or replace function public.atg_set_member_role(member_input uuid,role_input text,semester_input text) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.current_member_id();m atg_private.members%rowtype;desk text;old_desk text;begin
if not atg_private.is_org_manager() then raise exception 'President or VP Internal Relations access required';end if;
select * into m from atg_private.members where id=member_input and active for update;
if not found or m.id=actor or m.role='President' then raise exception 'The President and your own role are protected';end if;
if semester_input !~ '^(Winter|Summer|Fall) [0-9]{4}$' or role_input not in ('Member','Senior Advisor','VP Professional Development','VP Investments','VP Operations','VP Recruitment','VP Internal Relations','VP External Relations','VP Education','TMT Sector Head','Fixed Income Sector Head','Healthcare Sector Head','Industrials Sector Head','REGAL Sector Head','Global Equities Sector Head','Social Media Chair','Events Chair','Operations Chair','Recruitment Chair') then raise exception 'Choose a supported role and semester';end if;
old_desk:=case m.role when 'TMT Sector Head' then 'TMT' when 'Fixed Income Sector Head' then 'Fixed Income / Special Situations' when 'Healthcare Sector Head' then 'Healthcare' when 'Industrials Sector Head' then 'Industrials / Energy' when 'REGAL Sector Head' then 'REGAL' when 'Global Equities Sector Head' then 'Global Equities' end;
desk:=case role_input when 'TMT Sector Head' then 'TMT' when 'Fixed Income Sector Head' then 'Fixed Income / Special Situations' when 'Healthcare Sector Head' then 'Healthcare' when 'Industrials Sector Head' then 'Industrials / Energy' when 'REGAL Sector Head' then 'REGAL' when 'Global Equities Sector Head' then 'Global Equities' end;
update atg_private.members set role=role_input,board_member=role_input like 'VP %',sector_head=desk is not null where id=m.id;
insert into atg_private.member_terms(member_id,semester,standing,sector_head) select m.id,semester_input,atg_private.standing_for(m.id,semester_input),desk is not null where atg_private.standing_for(m.id,semester_input) is not null on conflict(member_id,semester) do update set sector_head=excluded.sector_head;
if old_desk is not null and old_desk is distinct from desk then delete from atg_private.desk_material_editors where member_id=m.id and sector=old_desk;end if;
if desk is not null then insert into atg_private.desk_material_editors(member_id,sector,assigned_by) values(m.id,desk,actor) on conflict(member_id,sector) do nothing;end if;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'member.role_updated',m.id,jsonb_build_object('previous',m.role,'role',role_input,'semester',semester_input));end $$;

create or replace function public.atg_restore_member(member_input uuid,reason_input text) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.current_member_id();begin
if not atg_private.is_org_manager() or length(trim(coalesce(reason_input,''))) not between 5 and 2000 then raise exception 'Organization administrator and a reason required';end if;
update atg_private.members set active=true where id=member_input and not active;if not found then raise exception 'Inactive member not found';end if;
update atg_private.discipline_cases set restored_at=now() where member_id=member_input and status='removed' and restored_at is null;
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'member.restored',member_input,jsonb_build_object('reason',trim(reason_input)));end $$;
revoke all on function public.atg_restore_member(uuid,text) from public,anon,authenticated;

-- User-facing functions remain revoked while the new workflows are verified.
revoke all on function public.atg_discipline_workspace(text),public.atg_add_participation_strike(uuid,text,text,text),public.atg_void_strike(uuid,text),public.atg_decide_discipline(uuid,text,text),public.atg_my_strike_history(text),public.atg_role_workspace(),public.atg_set_member_role(uuid,text,text) from public,anon,authenticated;
commit;
