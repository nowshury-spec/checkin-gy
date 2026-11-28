# CheckIn GY

Patient self check-in kiosk, nurse triage, doctor view and waiting-room display for clinics in Guyana.

- Staff screen: `/`
- Patient kiosk: `/?kiosk=<kiosk key>`
- Waiting-room TV: `/?display=<clinic code>`

Backed by Supabase (row-level security: kiosks can only submit check-ins; only signed-in staff can read their own clinic's patients).
Patient-reported intake only, not a diagnosis.
