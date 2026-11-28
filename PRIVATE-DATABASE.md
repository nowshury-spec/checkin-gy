# Setting up a private database for a hospital

Use this when a hospital buys the **private database upgrade**. Their patients, staff, kiosks and ads live in their own Supabase project, completely separate from every other clinic. The same CheckIn GY website serves them through their own links.

## 1. Create their Supabase project
1. In Supabase, create a new project (ideally in an organisation the hospital pays for). Pick the region closest to Guyana, for example `us-east-1`.
2. Turn on **Authentication → Settings → Leaked password protection**.

## 2. Install CheckIn GY
1. Open the project's **SQL Editor**.
2. Paste the whole of `supabase/install.sql` and press **Run**.

## 3. Install the staff-login service
Deploy `supabase/functions/manage-staff/index.ts` as an Edge Function named **`manage-staff`** (keep "Verify JWT" on). Claude can do this for you if the project is connected.

## 4. Create the hospital's admin account
1. **Authentication → Users → Add user**: enter the hospital admin's email and a strong password, and tick "Auto confirm".
2. In the SQL Editor, run (with their email):
   ```sql
   insert into public.platform_admins (user_id)
   select id from auth.users where email = 'admin@hospital.gy';
   ```

## 5. Register it in CheckIn GY
1. Sign in to the main CheckIn GY admin screen.
2. Under **Private databases**, enter the hospital name, a short code (e.g. `GPHC`), the project URL (`https://xxxx.supabase.co`) and the **publishable** key (Project Settings → API Keys). **Never** use a secret or service-role key.
3. Copy their link (`…/checkin-gy/?site=GPHC`) and send it to the hospital admin.

## 6. The hospital admin finishes setup
At their link they sign in and use the **Admin** tab to add their clinics, kiosks, TV screens and staff. All their kiosk and TV links include `&site=GPHC`, so every screen talks only to their database.

## Switching a hospital off
In the main admin screen, **Switch off** their private database entry. Their links stop working immediately; their data stays untouched in their own project.
