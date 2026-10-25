-- perform_season_reset soft-resets EVERY player's rating. It was executable by
-- any signed-in user, and the app (SeasonManager) calls it when it thinks a new
-- singles season began — by its own month maths, which no longer matches
-- admin-set seasons. Server/admin only from now on; the app's call fails
-- quietly (it's wrapped in do/catch) and build 6 stops making it.
revoke execute on function public.perform_season_reset() from public, anon, authenticated;
grant execute on function public.perform_season_reset() to service_role;
