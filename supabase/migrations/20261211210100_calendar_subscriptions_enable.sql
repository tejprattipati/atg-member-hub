revoke all on function public.atg_calendar_subscription(text) from public,anon;
grant execute on function public.atg_calendar_subscription(text) to authenticated;
notify pgrst,'reload schema';
