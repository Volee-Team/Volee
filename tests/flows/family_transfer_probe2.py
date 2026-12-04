"""Second half: the member signs in with the new email and accepts."""
import sys, os
sys.path.insert(0, os.path.dirname(__file__)); from vh import *
K = 'xferprobe@volee.test'
p = rpc(K, 'family_transfer_pending')
check("member sees a pending transfer from Alex", p and p.get('owner_name') == 'Alex Doyle', str(p))
check("18+ junior is asked for an NTRP", p and p.get('needs_ntrp') is True, str(p))
expect_error("accept without NTRP refused", lambda: rpc(K, 'family_transfer_accept', {"p_ntrp": None}), "NTRP")
expect_error("invalid NTRP refused", lambda: rpc(K, 'family_transfer_accept', {"p_ntrp": 3.7}), "NTRP")
r = rpc(K, 'family_transfer_accept', {"p_ntrp": 3.5}); check("accepted + converted", r.get('converted_to_adult') is True, str(r))
me = get(K, 'profiles', f"id=eq.{U[K]}&select=ntrp,tier,gender,rating,age_group")[0]
check("now an adult: 3.5, Womens, rating 350, no tier", me['ntrp'] == 3.5 and me['tier'] is None and me['gender'] == 'Womens' and me['rating'] == 350, str(me))
check("no longer in the family", rpc('alex.doyle', 'family_transfer_overview') == [], str(rpc('alex.doyle', 'family_transfer_overview')))
check("nothing pending any more", rpc(K, 'family_transfer_pending') is None)
matrix()
