# send-push Edge Function

Sends APNs push notifications from Supabase to Volee users.

## One-Time Setup

### 1. APNs Key
1. Go to [App Store Connect → Keys](https://appstoreconnect.apple.com/access/api)
2. Create a key with **Apple Push Notifications service (APNs)** enabled
3. Download the `.p8` file — you only get one chance

### 2. Add Supabase Secrets
In **Supabase Dashboard → Edge Functions → Secrets**, add:

| Secret | Value |
|--------|-------|
| `APNS_KEY_ID` | 10-char key ID from App Store Connect |
| `APNS_TEAM_ID` | 10-char Apple Developer Team ID |
| `APNS_BUNDLE_ID` | `com.yourname.volee` |
| `APNS_PRIVATE_KEY` | Full `.p8` file contents (include `-----BEGIN PRIVATE KEY-----` header) |

### 3. Deploy
```bash
supabase functions deploy send-push
```

### 4. Wire Up Database Webhooks
In **Supabase Dashboard → Database → Webhooks**, create one webhook per event:

| Table | Event | Notification |
|-------|-------|--------------|
| `challenges` | INSERT | "New Challenge!" → `to_user` |
| `challenges` | UPDATE (status=accepted) | "Challenge Accepted" → `from_user` |
| `challenges` | UPDATE (status=counter_offered) | "Counter Offer" → `from_user` |
| `challenges` | UPDATE (status=score_pending) | "Confirm Score" → other player |
| `friendships` | INSERT | "Friend Request" → `friend_id` |
| `friendships` | UPDATE (status=accepted) | "Request Accepted" → `user_id` |

Each webhook should POST to:
```
https://<your-project>.supabase.co/functions/v1/send-push
```
with a JSON body constructed from the record fields.

### 5. Xcode — Enable Push Capability
In Xcode → Target → Signing & Capabilities → **+ Capability** → **Push Notifications**

Also make sure your provisioning profile has Push Notifications enabled in App Store Connect.
