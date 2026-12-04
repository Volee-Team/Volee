-- 2026_09_25_ml_shadow_forecasts.sql
--
-- John 2026-09-25: "build it into matchmaking but don't have it affect the
-- matchmaking at all. Just make it so that it has a win chance for matches as
-- a new stat but doesn't report it to the users, just available in the db."
--
-- SHADOW MODE for the Volee-ML model (github.com/jdsouz07/Volee-ML).
--
-- WHAT HAPPENS
--   * When a singles challenge becomes ACCEPTED (direct, counter-offer, or an
--     open challenge being taken), a forecast row is written to
--     ml_forecasts: the model's chance that the challenger wins, Glicko-2's
--     chance (what Volee already believes), the margin-aware Glicko chance,
--     and every feature the model used — frozen at that moment.
--   * When the match is reported (a row lands in matches with that
--     challenge_id), the forecast is resolved: who actually won.
--   * Every ranked match also updates a SHADOW margin-aware rating per player
--     (ml_shadow_ratings) and a rating-history snapshot (ml_rating_history,
--     for the model's momentum feature). Volee's real ratings are untouched.
--
-- WHAT DOES NOT HAPPEN
--   Nothing here is visible to players. Nothing changes matchmaking, ladder
--   position, ratings, challenges or notifications. All tables are locked to
--   the service role; the only client-callable function is an admin-only
--   scoreboard. Every trigger swallows its own errors, so a bug here can never
--   block a challenge or a score report.
--
-- SCOPE
--   Adult singles only (both players have an NTRP). The model learned from
--   adult pros; a forecast for a 9-year-old would be a guess. Junior and
--   cross-bracket challenges still get a row, marked out of scope, with only
--   the Glicko number, so coverage can be measured.
--
-- NO BACKFILL
--   Past matches aren't forecast retroactively: profiles only hold TODAY's
--   ratings, so scoring old matches with them would leak the future. The
--   record starts now and is honest from the first row.
--
-- THE MODEL ITSELF lives in ml_models as numbers (scaling, weights, intercept),
-- inserted by Volee-ML's `python -m volee_ml.publish`. See the companion file
-- 2026_09_25_ml_model_v1.sql.

begin;

-- ---------------------------------------------------------------------------
-- 1. Tables (service role only)
-- ---------------------------------------------------------------------------

create table if not exists public.ml_models (
    id          uuid primary key default gen_random_uuid(),
    version     text not null unique,
    spec        jsonb not null,        -- features, mean, scale, weights, intercept, logit_features, margin_settings
    active      boolean not null default false,
    notes       text,
    created_at  timestamptz not null default now()
);
create unique index if not exists ml_models_one_active on public.ml_models (active) where active;

create table if not exists public.ml_forecasts (
    id            uuid primary key default gen_random_uuid(),
    challenge_id  uuid not null unique references public.challenges(id) on delete cascade,
    model_id      uuid references public.ml_models(id),
    player_a      uuid not null,                 -- the challenger (from_user); probabilities are "A wins"
    player_b      uuid not null,
    scope         text not null check (scope in ('adult_singles', 'junior', 'cross_bracket', 'no_model')),
    glicko_prob   double precision not null,     -- Volee's current Glicko-2 forecast
    margin_prob   double precision,              -- shadow margin-aware Glicko-2
    model_prob    double precision,              -- the Volee-ML model (null out of scope)
    features      jsonb,
    forecast_at   timestamptz not null default now(),
    match_id      uuid,
    a_won         boolean,
    resolved_at   timestamptz
);
create index if not exists ml_forecasts_resolved_idx on public.ml_forecasts (resolved_at) where resolved_at is not null;

create table if not exists public.ml_shadow_ratings (
    player_id      uuid primary key references public.profiles(id) on delete cascade,
    rating         double precision not null,
    rd             double precision not null,
    vol            double precision not null,
    last_match_at  timestamptz,
    updated_at     timestamptz not null default now()
);

create table if not exists public.ml_rating_history (
    id          bigint generated always as identity primary key,
    player_id   uuid not null references public.profiles(id) on delete cascade,
    match_id    uuid,
    rating      double precision not null,     -- Volee's rating right after the match
    created_at  timestamptz not null default now()
);
create index if not exists ml_rating_history_player_idx on public.ml_rating_history (player_id, created_at desc);

alter table public.ml_models enable row level security;
alter table public.ml_forecasts enable row level security;
alter table public.ml_shadow_ratings enable row level security;
alter table public.ml_rating_history enable row level security;
revoke all on public.ml_models, public.ml_forecasts, public.ml_shadow_ratings, public.ml_rating_history
    from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Small maths helpers
-- ---------------------------------------------------------------------------

-- Glicko-2 forecast that A beats B, with both uncertainties (glicko2.py: win_probability).
create or replace function public.ml_glicko_prob(ra double precision, rda double precision,
                                                 rb double precision, rdb double precision)
returns double precision
language sql immutable
set search_path = public, pg_temp
as $$
    select 1.0 / (1.0 + exp(
        -(1.0 / sqrt(1.0 + 3.0 * ((rda / 173.7178) ^ 2 + (rdb / 173.7178) ^ 2) / (pi() ^ 2)))
        * ((ra - rb) / 173.7178)));
$$;

-- Grow RD for each 4 idle weeks, capped at 350 (Volee's decay rule; glicko2.py).
create or replace function public.ml_inflate_rd(rd double precision, vol double precision, idle_days double precision)
returns double precision
language sql immutable
set search_path = public, pg_temp
as $$
    select least(350.0, sqrt(rd * rd + greatest(floor(coalesce(idle_days, 0) / 28.0), 0) * (vol * 173.7178) ^ 2));
$$;

-- Games for the WINNER and LOSER of a Volee score string.
-- Volee writes scores from the REPORTER's side ("mine-theirs"), so the winner
-- may be on either side. Whichever side took more sets is the winner.
-- Handles "6-4, 3-6, 10-8", "7-6 (8-6)", "[10-8]", Fast4 and pro sets. A
-- deciding match tiebreak counts as one game, as in the pro pipeline.
create or replace function public.ml_score_games(p_score text, out winner_games int, out loser_games int)
language plpgsql immutable
set search_path = public, pg_temp
as $$
declare
    seg text; l int; r int; n int := 0; nsegs int;
    left_sets int := 0; right_sets int := 0; left_games int := 0; right_games int := 0;
    is_mtb boolean;
begin
    if p_score is null or btrim(p_score) = '' then return; end if;
    nsegs := array_length(string_to_array(p_score, ','), 1);
    foreach seg in array string_to_array(p_score, ',') loop
        n := n + 1;
        is_mtb := position('[' in seg) > 0;
        seg := regexp_replace(seg, '\([^)]*\)', '', 'g');          -- drop "(8-6)" tiebreak detail
        seg := regexp_replace(seg, '[\[\]\s]', '', 'g');
        if seg !~ '^\d+-\d+$' then continue; end if;
        l := split_part(seg, '-', 1)::int; r := split_part(seg, '-', 2)::int;
        if l = r then continue; end if;
        if l > r then left_sets := left_sets + 1; else right_sets := right_sets + 1; end if;
        if is_mtb or (n = 3 and nsegs = 3 and greatest(l, r) >= 10) then
            -- match tiebreak = one game, to whoever won it
            if l > r then l := 1; r := 0; else l := 0; r := 1; end if;
        end if;
        left_games := left_games + l; right_games := right_games + r;
    end loop;
    if left_sets = 0 and right_sets = 0 then return; end if;
    if right_sets > left_sets then
        winner_games := right_games; loser_games := left_games;
    else
        winner_games := left_games; loser_games := right_games;
    end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. The model
-- ---------------------------------------------------------------------------

-- Logistic regression from the stored numbers: scale, weight, add, squash.
-- Same arithmetic as Volee-ML's export.demo_probability and docs/model.js.
create or replace function public.ml_predict(p_spec jsonb, p_features jsonb)
returns double precision
language plpgsql immutable
set search_path = public, pg_temp
as $$
declare
    total double precision := (p_spec ->> 'intercept')::double precision;
    i int; name text; x double precision; p double precision;
begin
    for i in 0 .. jsonb_array_length(p_spec -> 'features') - 1 loop
        name := p_spec -> 'features' ->> i;
        x := (p_features ->> name)::double precision;
        if x is null then return null; end if;
        if (p_spec -> 'logit_features') ? name then
            p := least(greatest(x, 1e-6), 1 - 1e-6);
            x := ln(p / (1 - p));
        end if;
        total := total + (p_spec -> 'weights' ->> i)::double precision
                         * (x - (p_spec -> 'mean' ->> i)::double precision)
                         / (p_spec -> 'scale' ->> i)::double precision;
    end loop;
    return 1.0 / (1.0 + exp(-total));
end;
$$;

-- One player's recent record, as the model's features.py defines it.
create or replace function public.ml_player_summary(p_player uuid, p_at timestamptz,
    out matches_played int, out last_played timestamptz,
    out form double precision, out games_share double precision, out momentum double precision)
language plpgsql stable
set search_path = public, pg_temp
as $$
declare
    wins int := 0; n int := 0; g_won int := 0; g_total int := 0; r record; sg record;
    newest double precision; oldest double precision; hist int;
begin
    select count(*), max(played_at) into matches_played, last_played
      from public.matches
     where (p1 = p_player or p2 = p_player) and p2 is not null and winner is not null and played_at < p_at;

    for r in
        select winner, score from public.matches
         where (p1 = p_player or p2 = p_player) and p2 is not null and winner is not null and played_at < p_at
         order by played_at desc limit 10
    loop
        n := n + 1;
        if r.winner = p_player then wins := wins + 1; end if;
        select * into sg from public.ml_score_games(r.score);
        if sg.winner_games is not null then
            g_won := g_won + case when r.winner = p_player then sg.winner_games else sg.loser_games end;
            g_total := g_total + sg.winner_games + sg.loser_games;
        end if;
    end loop;
    form := (wins + 2.5) / (n + 5.0);             -- smoothed towards 50%
    games_share := (g_won + 6.0) / (g_total + 12.0);

    -- Rating change across the last 6 snapshots (the last 5 matches).
    select count(*), max(rating) filter (where rn = 1), max(rating) filter (where rn = cnt)
      into hist, newest, oldest
      from (select rating, row_number() over (order by created_at desc) rn, count(*) over () cnt
              from (select rating, created_at from public.ml_rating_history
                     where player_id = p_player and created_at < p_at
                     order by created_at desc limit 6) h) x;
    momentum := case when hist >= 2 then newest - oldest else 0 end;
end;
$$;

-- Make sure a player has a shadow margin-aware rating, seeded from Volee's.
create or replace function public.ml_ensure_shadow(p_player uuid, p_settings jsonb)
returns void
language sql
set search_path = public, pg_temp
as $$
    insert into public.ml_shadow_ratings (player_id, rating, rd, vol)
    select id, coalesce(rating, 100),
           coalesce((p_settings ->> 'initial_rd')::double precision, 150),
           coalesce((p_settings ->> 'initial_vol')::double precision, 0.09)
      from public.profiles where id = p_player
    on conflict (player_id) do nothing;
$$;

-- Every feature for "A vs B, as of p_at". Keys match Volee-ML's FEATURES.
create or replace function public.ml_features(p_a uuid, p_b uuid, p_at timestamptz, p_settings jsonb)
returns jsonb
language plpgsql
set search_path = public, pg_temp
as $$
declare
    a record; b record; sa record; sb record; ma record; mb record;
    a_wins int; b_wins int; idle_a double precision; idle_b double precision;
begin
    select * into a from public.profiles where id = p_a;
    select * into b from public.profiles where id = p_b;
    select * into sa from public.ml_player_summary(p_a, p_at);
    select * into sb from public.ml_player_summary(p_b, p_at);
    perform public.ml_ensure_shadow(p_a, p_settings);
    perform public.ml_ensure_shadow(p_b, p_settings);
    select * into ma from public.ml_shadow_ratings where player_id = p_a;
    select * into mb from public.ml_shadow_ratings where player_id = p_b;
    select count(*) filter (where winner = p_a), count(*) filter (where winner = p_b)
      into a_wins, b_wins
      from public.matches
     where ((p1 = p_a and p2 = p_b) or (p1 = p_b and p2 = p_a)) and played_at < p_at;

    idle_a := extract(epoch from p_at - coalesce(ma.last_match_at, p_at)) / 86400;
    idle_b := extract(epoch from p_at - coalesce(mb.last_match_at, p_at)) / 86400;

    return jsonb_build_object(
        'glicko_prob', public.ml_glicko_prob(coalesce(a.rating, 100), coalesce(a.rating_deviation, 100),
                                             coalesce(b.rating, 100), coalesce(b.rating_deviation, 100)),
        'margin_prob', public.ml_glicko_prob(ma.rating, public.ml_inflate_rd(ma.rd, ma.vol, idle_a),
                                             mb.rating, public.ml_inflate_rd(mb.rd, mb.vol, idle_b)),
        'rating_diff', coalesce(a.rating, 100) - coalesce(b.rating, 100),
        'rd_a', coalesce(a.rating_deviation, 100),
        'rd_b', coalesce(b.rating_deviation, 100),
        'experience_diff', ln(1 + sa.matches_played) - ln(1 + sb.matches_played),
        'rest_days_a', ln(1 + least(coalesce(extract(epoch from p_at - sa.last_played) / 86400, 365), 365)),
        'rest_days_b', ln(1 + least(coalesce(extract(epoch from p_at - sb.last_played) / 86400, 365), 365)),
        'form_diff', sa.form - sb.form,
        'games_share_diff', sa.games_share - sb.games_share,
        'momentum_diff', sa.momentum - sb.momentum,
        'h2h_edge', (a_wins - b_wins)::double precision / (a_wins + b_wins + 2),
        'h2h_meetings', ln(1 + a_wins + b_wins),
        'age_a', coalesce(extract(epoch from p_at - a.date_of_birth::timestamptz) / (86400 * 365.25), 25),
        'age_b', coalesce(extract(epoch from p_at - b.date_of_birth::timestamptz) / (86400 * 365.25), 25),
        'is_womens', (a.gender = 'Womens')::int
    );
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Recording and resolving forecasts
-- ---------------------------------------------------------------------------

create or replace function public.ml_record_forecast(p_challenge uuid)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
    c record; a record; b record; m record; f jsonb; v_scope text;
begin
    select * into c from public.challenges where id = p_challenge;
    if c.id is null or c.from_user is null or c.to_user is null then return; end if;
    if exists (select 1 from public.ml_forecasts where challenge_id = c.id and resolved_at is not null) then
        return;  -- already played: the pre-match forecast is frozen
    end if;

    select * into a from public.profiles where id = c.from_user;
    select * into b from public.profiles where id = c.to_user;
    select * into m from public.ml_models where active limit 1;

    v_scope := case
        when m.id is null then 'no_model'
        when a.ntrp is not null and b.ntrp is not null then 'adult_singles'
        when a.ntrp is null and b.ntrp is null then 'junior'
        else 'cross_bracket' end;

    f := public.ml_features(c.from_user, c.to_user, now(), coalesce(m.spec -> 'margin_settings', '{}'::jsonb));

    insert into public.ml_forecasts (challenge_id, model_id, player_a, player_b, scope,
                                     glicko_prob, margin_prob, model_prob, features, forecast_at)
    values (c.id, m.id, c.from_user, c.to_user, v_scope,
            (f ->> 'glicko_prob')::double precision,
            (f ->> 'margin_prob')::double precision,
            case when v_scope = 'adult_singles' then public.ml_predict(m.spec, f) end,
            f, now())
    on conflict (challenge_id) do update set
        model_id = excluded.model_id, scope = excluded.scope,
        glicko_prob = excluded.glicko_prob, margin_prob = excluded.margin_prob,
        model_prob = excluded.model_prob, features = excluded.features, forecast_at = excluded.forecast_at;
end;
$$;

-- After a challenge is accepted: forecast. Never lets an error escape.
create or replace function public.ml_challenges_trigger()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $$
begin
    if new.status = 'accepted' and (tg_op = 'INSERT' or old.status is distinct from 'accepted') then
        perform public.ml_record_forecast(new.id);
    end if;
    return new;
exception when others then
    raise warning 'ml_challenges_trigger: %', sqlerrm;
    return new;
end;
$$;

drop trigger if exists ml_forecast_on_accept_trg on public.challenges;
create trigger ml_forecast_on_accept_trg
    after insert or update of status on public.challenges
    for each row execute function public.ml_challenges_trigger();

-- After a match row lands: resolve its forecast, update the shadow margin-aware
-- ratings, and snapshot both players' Volee ratings. Never lets an error escape.
create or replace function public.ml_matches_trigger()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp
as $$
declare
    m record; settings jsonb; w uuid; l uuid; sg record; share double precision; s double precision;
    wr record; lr record; wn record; ln_ record; idle_w double precision; idle_l double precision;
begin
    if new.challenge_id is not null and new.winner is not null then
        update public.ml_forecasts
           set match_id = new.id, a_won = (new.winner = player_a), resolved_at = now()
         where challenge_id = new.challenge_id and resolved_at is null;
    end if;

    if new.p2 is null or new.winner is null or coalesce(new.is_ranked, true) = false then
        return new;
    end if;

    -- Shadow margin-aware Glicko-2 (Volee-ML ratings.py): a win scores
    -- w + (1 - w) * share of games, instead of a flat 1.
    select * into m from public.ml_models where active limit 1;
    settings := coalesce(m.spec -> 'margin_settings', '{}'::jsonb);
    w := new.winner;
    l := case when new.winner = new.p1 then new.p2 else new.p1 end;
    perform public.ml_ensure_shadow(w, settings);
    perform public.ml_ensure_shadow(l, settings);
    select * into wr from public.ml_shadow_ratings where player_id = w;
    select * into lr from public.ml_shadow_ratings where player_id = l;

    select * into sg from public.ml_score_games(new.score);
    share := case when sg.winner_games is null or sg.winner_games + sg.loser_games = 0 then 1.0
                  else sg.winner_games::double precision / (sg.winner_games + sg.loser_games) end;
    s := coalesce((settings ->> 'margin_weight')::double precision, 0.75);
    s := s + (1 - s) * share;

    idle_w := extract(epoch from new.played_at - coalesce(wr.last_match_at, new.played_at)) / 86400;
    idle_l := extract(epoch from new.played_at - coalesce(lr.last_match_at, new.played_at)) / 86400;
    wr.rd := public.ml_inflate_rd(wr.rd, wr.vol, idle_w);
    lr.rd := public.ml_inflate_rd(lr.rd, lr.vol, idle_l);

    select * into wn from public.glicko2_update_after_period(wr.rating::numeric, wr.rd::numeric, wr.vol::numeric,
        jsonb_build_array(jsonb_build_object('rating', lr.rating, 'rd', lr.rd, 'score', s)));
    select * into ln_ from public.glicko2_update_after_period(lr.rating::numeric, lr.rd::numeric, lr.vol::numeric,
        jsonb_build_array(jsonb_build_object('rating', wr.rating, 'rd', wr.rd, 'score', 1 - s)));

    update public.ml_shadow_ratings set rating = wn.new_rating, rd = wn.new_rd, vol = wn.new_vol,
           last_match_at = new.played_at, updated_at = now() where player_id = w;
    update public.ml_shadow_ratings set rating = ln_.new_rating, rd = ln_.new_rd, vol = ln_.new_vol,
           last_match_at = new.played_at, updated_at = now() where player_id = l;

    -- Volee's own rating after this match (profiles were updated before the
    -- matches row was inserted), for the momentum feature.
    insert into public.ml_rating_history (player_id, match_id, rating, created_at)
    select id, new.id, rating, new.played_at from public.profiles where id in (new.p1, new.p2) and rating is not null;

    return new;
exception when others then
    raise warning 'ml_matches_trigger: %', sqlerrm;
    return new;
end;
$$;

drop trigger if exists ml_on_match_trg on public.matches;
create trigger ml_on_match_trg
    after insert on public.matches
    for each row execute function public.ml_matches_trigger();

revoke all on function public.ml_record_forecast(uuid), public.ml_challenges_trigger(), public.ml_matches_trigger(),
                       public.ml_features(uuid, uuid, timestamptz, jsonb), public.ml_player_summary(uuid, timestamptz),
                       public.ml_ensure_shadow(uuid, jsonb), public.ml_predict(jsonb, jsonb)
    from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 5. The scoreboard (admins only)
-- ---------------------------------------------------------------------------
-- How the model, Glicko-2 and the margin-aware rating are doing on real
-- Volee matches so far. Log loss: lower is better; a coin flip is 0.693.

create or replace function public.admin_ml_scoreboard()
returns jsonb
language sql stable security definer
set search_path = public, pg_temp
as $$
    with r as (
        select scope, a_won::int y,
               least(greatest(glicko_prob, 1e-6), 1 - 1e-6) g,
               least(greatest(margin_prob, 1e-6), 1 - 1e-6) mg,
               least(greatest(model_prob, 1e-6), 1 - 1e-6) mo
          from public.ml_forecasts f
         where resolved_at is not null
           -- Real players only: test accounts (@volee.test) would skew it.
           and not exists (select 1 from auth.users u
                            where u.id in (f.player_a, f.player_b) and u.email like '%@volee.test')
    )
    select case when not public.app_is_admin() then null else jsonb_build_object(
        'forecasts_total', (select count(*) from public.ml_forecasts),
        'note', 'Scores count real players only; forecasts involving @volee.test accounts are recorded but excluded.',
        'resolved', (select count(*) from r),
        'resolved_adult_singles', (select count(*) from r where scope = 'adult_singles'),
        'log_loss', (select jsonb_build_object(
            'glicko', avg(-(y * ln(g) + (1 - y) * ln(1 - g))),
            'margin_glicko', avg(-(y * ln(mg) + (1 - y) * ln(1 - mg))),
            'model', avg(-(y * ln(mo) + (1 - y) * ln(1 - mo))))
            from r where scope = 'adult_singles'),
        'accuracy', (select jsonb_build_object(
            'glicko', avg(((g > 0.5)::int = y)::int),
            'margin_glicko', avg(((mg > 0.5)::int = y)::int),
            'model', avg(((mo > 0.5)::int = y)::int))
            from r where scope = 'adult_singles'),
        'active_model', (select version from public.ml_models where active)
    ) end;
$$;
revoke all on function public.admin_ml_scoreboard() from public, anon;
grant execute on function public.admin_ml_scoreboard() to authenticated;

commit;
