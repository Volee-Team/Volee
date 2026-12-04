"""One-command multi-user regression against the live project, @volee.test only.

    python3 tests/flows/regression.py            # S1 S2 S5 S6
    python3 tests/flows/regression.py S5,S6      # a subset
    python3 tests/flows/regression.py S7         # flex — see warning

S7 posts a Flex request. Doubles push is live, so an unfiltered request would
notify real Charlotte players; S7 therefore filters to level 2.0 only, which
no real adult currently holds. It is still opt-in.

Needs the seeded world from docs/doubles-testing-guide.md: an ACTIVE doubles
season, and teams Dubuquers (Marcus+Danny), The goats (Jonah's four),
Seed Test One (Sam+Theo), Seed Test Two (Owen+Alex).
"""
import sys, os
sys.path.insert(0, os.path.dirname(__file__)); from vh import *

ONLY = set(sys.argv[1].split(',')) if len(sys.argv) > 1 else {"S1", "S2", "S5", "S6"}

def scenario(tag, title, body):
    if tag not in ONLY: return
    print(f"\n== {tag} {title}")
    try: body()
    except Exception as e: check(f"{tag} ran to completion", False, str(e)[:300])

def team(name):
    rows = get('sam.ellis', 'doubles_teams', f"name=eq.{name.replace(' ', '%20')}&state=eq.confirmed&select=id")
    if not rows: raise RuntimeError(f"team '{name}' not found — reseed")
    return rows[0]['id']

def one(v): return v if isinstance(v, str) else v[0]

def s1():
    c = post('sam.ellis', 'challenges', {"from_user": U['sam.ellis'], "to_user": U['theo.vance'], "sport": "tennis",
             "status": "pending", "message": "regression S1", "scheduled_for": iso(-1), "challenge_type": "direct",
             "is_ranked": True, "city": "Asheville, NC"})
    cid = c['id']
    patch('theo.vance', 'challenges', f"id=eq.{cid}", {"status": "accepted"})
    check("S1 accepted", get('sam.ellis', 'challenges', f"id=eq.{cid}&select=status")[0]['status'] == 'accepted')
    patch('sam.ellis', 'challenges', f"id=eq.{cid}", {"status": "score_pending", "proposed_score": "6-3, 6-4",
          "proposed_winner": U['sam.ellis'], "proposed_by": U['sam.ellis'], "score_proposed_at": iso(0)})
    rpc('theo.vance', 'report_match_result', {"p_challenge_id": cid, "p_winner_id": U['sam.ellis'], "p_score": "6-3, 6-4"})
    check("S1 completed", get('sam.ellis', 'challenges', f"id=eq.{cid}&select=status")[0]['status'] == 'completed')
    m = get('sam.ellis', 'matches', f"challenge_id=eq.{cid}&select=score,p1_rank_before,p1_rank_after")
    check("S1 match linked with score + ladder movement", m and m[0]['score'] == '6-3, 6-4' and m[0]['p1_rank_before'] is not None, str(m))

def s2():
    c = post('owen.pike', 'challenges', {"from_user": U['owen.pike'], "to_user": U['noah.brandt'], "sport": "tennis",
             "status": "pending", "message": "regression S2", "scheduled_for": iso(2), "challenge_type": "direct",
             "is_ranked": True, "city": "Asheville, NC"})
    cid = c['id']
    rpc('noah.brandt', 'counter_challenge', {"p_challenge_id": cid, "p_new_date": iso(3), "p_message": "later?",
        "p_location": None, "p_location_lat": None, "p_location_lng": None})
    check("S2 counter offered", get('owen.pike', 'challenges', f"id=eq.{cid}&select=status")[0]['status'] == 'counter_offered')
    rpc('owen.pike', 'accept_counter_challenge', {"p_challenge_id": cid})
    check("S2 counter accepted", get('owen.pike', 'challenges', f"id=eq.{cid}&select=status")[0]['status'] == 'accepted')
    d = post('owen.pike', 'challenges', {"from_user": U['owen.pike'], "to_user": U['luca.moretti'], "sport": "tennis",
             "status": "pending", "message": "regression S2 decline", "scheduled_for": iso(2), "challenge_type": "direct",
             "is_ranked": True, "city": "Asheville, NC"})
    patch('luca.moretti', 'challenges', f"id=eq.{d['id']}", {"status": "declined"})
    check("S2 declined", get('owen.pike', 'challenges', f"id=eq.{d['id']}&select=status")[0]['status'] == 'declined')

def send(u, to_team, players=None, days=1, msg="regression"):
    return one(rpc(u, 'doubles_send_challenge', {"p_challenged_team_id": to_team, "p_match_kind": "competitive",
        "p_scheduled_for": iso(days), "p_location_name": "Weaver Park", "p_location_lat": None, "p_location_lng": None,
        "p_message": msg, "p_players": players}))

def s5():
    cid = send('sam.ellis', team('Dubuquers'), msg="regression S5")
    rpc('marcus.reed', 'doubles_respond_to_challenge', {"p_challenge_id": cid, "p_action": "accept", "p_players": None})
    expect_error("S5 invalid set refused", lambda: rpc('sam.ellis', 'doubles_report_score', {"p_challenge_id": cid,
        "p_sets": [{"challenger_games": 6, "challenged_games": 5}, {"challenger_games": 6, "challenged_games": 2}],
        "p_default_reason": None, "p_defaulting_team_id": None}), "valid set")
    mid = one(rpc('sam.ellis', 'doubles_report_score', {"p_challenge_id": cid,
        "p_sets": [{"challenger_games": 7, "challenged_games": 6, "challenger_tiebreak": 7, "challenged_tiebreak": 4},
                   {"challenger_games": 6, "challenged_games": 2}], "p_default_reason": None, "p_defaulting_team_id": None}))
    expect_error("S5 reporter can't confirm own score", lambda: rpc('sam.ellis', 'doubles_settle_score', {"p_match_id": mid, "p_confirm": True}), "other team")
    rpc('marcus.reed', 'doubles_settle_score', {"p_match_id": mid, "p_confirm": True})
    check("S5 confirmed", get('sam.ellis', 'doubles_challenges', f"id=eq.{cid}&select=state")[0]['state'] == 'confirmed')
    st = get('sam.ellis', 'doubles_standings', "team_name=eq.Seed%20Test%20One&select=wins,win_ratio,position")
    check("S5 standings row has wins + win_ratio", st and st[0]['wins'] >= 1 and st[0]['win_ratio'] is not None, str(st))
    rpc('sam.ellis', 'doubles_rate_match', {"p_stars": 4, "p_match_id": mid, "p_flex_request_id": None, "p_tags": [], "p_comment": None})
    check("S5 rated, nothing pending for that match", all(p.get('match_id') != mid for p in rpc('sam.ellis', 'doubles_pending_ratings')))
    cands = rpc('marcus.reed', 'doubles_sandbag_candidates', {"p_match_id": mid})
    check("S5 sandbag candidates are the opponents", sorted(c['display_name'] for c in cands) == ['Sam Ellis', 'Theo Vance'], str(cands))

def s6():
    goats = team('The goats')
    expect_error("S6 4-player challenger must name a pair", lambda: send('jonah.frye', team('Seed Test Two')), "Pick which two")
    cid = send('owen.pike', goats, msg="regression S6")
    expect_error("S6 4-player accept without lineup refused", lambda: rpc('jonah.frye', 'doubles_respond_to_challenge',
        {"p_challenge_id": cid, "p_action": "accept", "p_players": None}), "Pick which two")
    rpc('jonah.frye', 'doubles_respond_to_challenge', {"p_challenge_id": cid, "p_action": "accept", "p_players": [U['jonah.frye'], U['ravi.shah']]})
    rpc('jonah.frye', 'doubles_set_lineup', {"p_challenge_id": cid, "p_players": [U['jonah.frye'], U['noah.brandt']]})
    row = get('owen.pike', 'doubles_challenges', f"id=eq.{cid}&select=challenged_players")[0]
    check("S6 sub swapped in", U['noah.brandt'] in row['challenged_players'], str(row))
    sets = [{"challenger_games": 6, "challenged_games": 4}, {"challenger_games": 3, "challenged_games": 6},
            {"challenger_games": 10, "challenged_games": 8, "is_match_tiebreak": True}]
    mid = one(rpc('owen.pike', 'doubles_report_score', {"p_challenge_id": cid, "p_sets": sets, "p_default_reason": None, "p_defaulting_team_id": None}))
    rpc('jonah.frye', 'doubles_settle_score', {"p_match_id": mid, "p_confirm": False})
    check("S6 dispute reopens (played, no match row)", get('owen.pike', 'doubles_challenges', f"id=eq.{cid}&select=state")[0]['state'] == 'played'
          and not get('owen.pike', 'doubles_matches', f"challenge_id=eq.{cid}&select=id"))
    mid2 = one(rpc('jonah.frye', 'doubles_report_score', {"p_challenge_id": cid, "p_sets": sets, "p_default_reason": None, "p_defaulting_team_id": None}))
    rpc('owen.pike', 'doubles_settle_score', {"p_match_id": mid2, "p_confirm": True})
    check("S6 re-report confirmed", get('owen.pike', 'doubles_challenges', f"id=eq.{cid}&select=state")[0]['state'] == 'confirmed')

def s7():
    rid = one(rpc('elena.ruiz', 'doubles_flex_create_request', {"p_scheduled_for": iso(2), "p_partner_id": None,
        "p_duration_minutes": None, "p_location_name": "Weaver Park", "p_location_lat": None, "p_location_lng": None,
        "p_any_level": False, "p_levels": [2.0], "p_gender": "Mixed", "p_approval_mode": "first_to_fill"}))
    check("S7 request created (2.0-only filter, reaches no real player)", bool(rid))
    mine = rpc('elena.ruiz', 'doubles_flex_my_matches')
    check("S7 host sees it in My Matches", any(m.get('id') == rid for m in mine), str(mine)[:160])

scenario("S1", "singles: challenge → accept → score → confirm", s1)
scenario("S2", "singles: counter-offer + decline", s2)
scenario("S5", "doubles: full loop, score rules, rating, flag candidates", s5)
scenario("S6", "doubles: lineups, sub, dispute, re-report", s6)
scenario("S7", "flex: filtered request", s7)
matrix()
sys.exit(0 if all(ok for _, ok, _ in results) else 1)
