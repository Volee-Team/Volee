#!/usr/bin/env bash
# After `supabase db reset`: the local database has the shape production had
# when the baseline was taken (2026-12-05). Counts are of the public schema:
# 44 tables, every one with row level security on, 71 policies, 3 views,
# 184 functions, and the avatars storage bucket. A later migration that adds
# objects raises the count, so the check is ">=" except for RLS, which must
# hold for every table.
set -u
DB=$(docker ps -qf name=supabase_db_ | head -1)
[ -n "$DB" ] || { echo "::error::No local supabase_db container. Run supabase start."; exit 1; }
q() { docker exec -i "$DB" psql -U postgres -d postgres -Atc "$1"; }
FAIL=0
check() {  # LABEL ACTUAL OP EXPECTED
  if [ "$2" "$3" "$4" ] 2>/dev/null; then echo "  ok    $1: $2"; else echo "::error::$1: got $2, expected $3 $4"; FAIL=1; fi
}
# Tables that belong to an extension (PostGIS's spatial_ref_sys) are left out.
OWN="not exists (select 1 from pg_depend d where d.objid = format('public.%I', tablename)::regclass and d.deptype = 'e')"
check "public tables"            "$(q "select count(*) from pg_tables where schemaname='public' and $OWN")" -ge 44
check "public tables without RLS" "$(q "select count(*) from pg_tables where schemaname='public' and not rowsecurity and $OWN")" -eq 0
check "public policies"          "$(q "select count(*) from pg_policies where schemaname='public'")" -ge 71
check "public views"             "$(q "select count(*) from pg_views where schemaname='public'")" -ge 3
check "public functions"         "$(q "select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and not exists (select 1 from pg_depend d where d.objid=p.oid and d.deptype='e')")" -ge 184
check "avatars bucket"           "$(q "select count(*) from storage.buckets where id='avatars' and public")" -eq 1
check "storage policies"         "$(q "select count(*) from pg_policies where schemaname='storage' and tablename='objects'")" -ge 4
# supabase/seed.sql: five fake accounts, each with a profile, none real.
check "seed accounts"            "$(q "select count(*) from auth.users u join public.profiles p on p.id=u.id where u.email like '%@volee.test'")" -eq 5
check "accounts not from the seed" "$(q "select count(*) from auth.users where email not like '%@volee.test'")" -eq 0
[ "$FAIL" -eq 0 ] && echo "Baseline shape OK." || exit 1
