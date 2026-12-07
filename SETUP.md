# Vow — setup (about 20 minutes)

## 1. Database (Supabase)
1. Open your new **Vow** project in Supabase.
2. Left menu: **SQL Editor** → **New query**.
3. Open `schema.sql`, copy all of it, paste, press **Run**. You should see "Success". It's safe to run again if needed.

## 2. Connect the app
1. In Supabase, click **Connect** at the top (or **Project Settings → API Keys**).
2. Copy the **Project URL** and the **publishable key** (starts `sb_publishable_`; the older "anon" key also works).
3. Open `config.js` and paste them in place of the placeholders. Save.
   (These two values are meant to be public; your data is protected by the database rules.)

## 3. Put it online (Netlify)
1. Sign in or sign up at netlify.com (free) first, so the site is kept.
2. Go to **app.netlify.com/drop** and drag the whole `vow` folder onto the page.
3. You get a link like `https://something-random.netlify.app`. Optional: Site configuration → change site name, e.g. `vow-josh`.
4. To update later: Deploys → drag the folder in again.

## 4. Tell Supabase your link
1. Supabase → **Authentication → URL Configuration**.
2. **Site URL**: paste your Netlify link.
3. **Redirect URLs**: add the same link. Save.

## 5. Use it
1. Open the link on your phone → enter your email → tap the link in the email.
2. Tap **edit name**, then **+ New vow**.
3. Add to home screen: Chrome menu ⋮ → **Add to Home screen**.
4. **Invite mates**: Your crew → Invite mates → add each mate's email → **Copy invite message** → paste to the group chat.
   They must sign in with that exact email.

## Good to know
- Check-ins are filmed live in the app (up to 30 seconds). No gallery uploads.
- The server enforces the rules: you can only check in for today, before your deadline, and you can't change a vow's dates or deadline after starting.
- Supabase's built-in email only sends a few sign-in emails per hour. If a mate doesn't get one, wait a bit and try again. (Fix later by adding your own email service under Authentication → Emails → SMTP.)
- Free Supabase projects pause after about a week with no activity; daily check-ins keep it awake.



