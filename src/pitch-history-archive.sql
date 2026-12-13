begin;
alter table atg_private.pitch_history_summaries alter column yes_count drop not null,alter column no_count drop not null;
alter table atg_private.pitch_history_summaries drop constraint if exists pitch_history_summaries_ic_decision_check;
alter table atg_private.pitch_history_summaries add constraint pitch_history_summaries_ic_decision_check check(ic_decision in('approved','declined','unknown'));
alter table atg_private.pitch_history_summaries add column if not exists presentation_date date,add column if not exists presentation_label text,add column if not exists deck_url text,add column if not exists model_url text,add column if not exists source_note text,add column if not exists source_url text;
create or replace function public.atg_pitch_history() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;begin if atg_private.current_member_id()is null then raise exception 'Member access required';end if;
select coalesce(jsonb_agg(to_jsonb(q)order by q.presentation_month desc,q.title),'[]')into result from(
select h.id,h.title,h.ticker,h.exchange,h.sector,h.presentation_month,h.yes_count::bigint,h.no_count::bigint,h.ic_decision,h.illustrative,h.presentation_date,h.presentation_label,h.deck_url,h.model_url,h.source_note from atg_private.pitch_history_summaries h
union all select p.id::text,p.title,p.ticker,p.exchange,atg_private.desk_key(p.sector),date_trunc('month',coalesce(p.presentation_date::timestamptz,p.ic_recorded_at,p.archived_at))::date,(select count(*)from atg_private.member_votes where poll_id=v.id and choice='yes'),(select count(*)from atg_private.member_votes where poll_id=v.id and choice='no'),p.ic_decision,false,p.presentation_date::date,null::text,p.deck_url,p.model_url,null::text from atg_private.pitches p left join lateral(select id from atg_private.vote_polls where pitch_id=p.id order by opens_at desc limit 1)v on true where p.archived_at is not null or(p.ic_decision in('approved','declined')and(p.added_to_fund_at is not null or p.ic_decision='declined'))
)q;return result;end $$;
revoke all on function public.atg_pitch_history() from public,anon,authenticated;grant execute on function public.atg_pitch_history()to authenticated;
commit;
