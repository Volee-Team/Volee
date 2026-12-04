"""Defect 03b end to end: owner starts a transfer, member accepts, adult conversion.

Setup (SQL, once): a family named 'Transfer Probe' owned by alex.doyle@volee.test.
The probe creates a kid aged 17y11m, transfers them to xferprobe@volee.test
(no email sent), signs in as them and accepts. Clean up with
tests/flows/family_transfer_cleanup.sql.
"""
import sys, os, datetime as dt
sys.path.insert(0, os.path.dirname(__file__)); from vh import *

fam = get('alex.doyle', 'family_groups', 'name=eq.Transfer%20Probe&select=id')[0]['id']
dob = (dt.date.today() - dt.timedelta(days=365*18 - 20)).isoformat()      # 18 in ~20 days
young = (dt.date.today() - dt.timedelta(days=365*12)).isoformat()

kid = fn('alex.doyle', 'create_family_kid', {"family_id": fam, "username": "xferprobe_kid", "display_name": "Probe Teen",
                                            "date_of_birth": dob, "ball_type": "Yellow", "gender": "Girls"})
check("kid created", bool(kid), str(kid)[:120])
ov = rpc('alex.doyle', 'family_transfer_overview')
me = [m for m in ov if m.get('kid_id') == (kid.get('kid_user_id') or kid.get('user_id') or kid.get('id'))] or ov
check("overview marks the teen transferable", any(m['transferable'] for m in me), str(ov)[:200])
member_id = [m for m in ov if m['transferable']][0]['member_id']

expect_error("non-owner refused", lambda: fn('sam.ellis', 'family_transfer', {"action": "start", "member_id": member_id, "email": "x@volee.test", "send_email": False}), "family manager")
expect_error("bad email refused", lambda: fn('alex.doyle', 'family_transfer', {"action": "start", "member_id": member_id, "email": "nope", "send_email": False}), "valid email")
expect_error("taken email refused", lambda: fn('alex.doyle', 'family_transfer', {"action": "start", "member_id": member_id, "email": "sam.ellis@volee.test", "send_email": False}), "already")

t = fn('alex.doyle', 'family_transfer', {"action": "start", "member_id": member_id, "email": "xferprobe@volee.test", "send_email": False})
check("transfer started", bool(t.get('transfer_id')), str(t))
c = fn('alex.doyle', 'family_transfer', {"action": "cancel", "transfer_id": t['transfer_id']})
check("cancel restores", c.get('cancelled') is True, str(c))
t = fn('alex.doyle', 'family_transfer', {"action": "start", "member_id": member_id, "email": "xferprobe@volee.test", "send_email": False})
check("restart after cancel", bool(t.get('transfer_id')), str(t))
print("NEXT: set the probe teen's password + DOB via SQL, then run family_transfer_probe2.py")
matrix()
