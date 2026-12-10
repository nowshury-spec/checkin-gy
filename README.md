# CheckIn GY

Patient self check-in kiosk, nurse triage, doctor view and waiting-room display for clinics in Guyana.

- Staff screen: `/`
- Patient kiosk: `/?kiosk=<kiosk key>`
- Waiting-room TV: `/?display=<clinic code>`

Backed by Supabase (row-level security: kiosks can only submit check-ins; only signed-in staff can read their own clinic's patients).
Patient-reported intake only, not a diagnosis.


## Offline mode

Kiosks keep working when the internet drops.

- The app is saved on each tablet, so it still opens with no internet. Each tablet must be set up online once.
- A patient who checks in offline gets a short code such as **K-3**. Emergencies are still told to go straight to the nurse.
- Offline check-ins wait on the tablet and are sent automatically when the internet returns, keeping the patient's real arrival time so nobody loses their place. A tablet never sends the same check-in twice.
- The kiosk shows an orange **Offline** badge with the number of check-ins waiting to send.
- Staff and TV screens show the code (e.g. K-3) for those patients, and doctors can look them up by code.
- Patient details are never kept in the app's saved copy; they stay on the tablet only until they're sent.

Private hospital databases need the `-- 6. Offline mode` section of `supabase/install.sql` applied.
