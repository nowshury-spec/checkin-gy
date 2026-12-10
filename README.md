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

## Export to health records (FHIR)

Staff can download check-ins in **HL7 FHIR R4**, the standard used by OpenMRS, HAPI FHIR and most national EHR systems.

- **One patient:** open the patient and tap **Download for EHR (FHIR)**.
- **Whole day:** tap **Download all of today's check-ins for EHR (FHIR)** under the queue.

Each file is a FHIR `transaction` Bundle that an EHR can import in one step. It contains:

| CheckIn GY | FHIR resource |
| --- | --- |
| Patient name, sex, phone, eHealth/ID number, age | Patient |
| The visit: ticket, priority, status, room, summary | Encounter (priority EM/UR/R) |
| Symptoms per body area | Observation, LOINC 8661-1 (chief complaint) |
| Pain score, duration, trend | Observation, LOINC 72514-3 |
| Vital signs | Observation (vital-signs), LOINC + UCUM units |
| Health conditions | Condition (unconfirmed, patient-reported) |
| Allergies, daily medicines | AllergyIntolerance, MedicationStatement |
| Pregnancy, smoking | Observation, LOINC 82810-3, 72166-2 |
| Warning signs | Flag |

Everything is marked as patient-reported, not a diagnosis. The file is built on the staff member's device from data they can already see.
