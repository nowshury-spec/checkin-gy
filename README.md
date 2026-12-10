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

## Check in from home

Patients fill in the check-in form on their own phone before they leave home, then skip the kiosk.

1. Share the clinic's **home check-in link** (`?home=CODE`, listed on the admin screen) on WhatsApp, Facebook or posters.
2. The form is saved **on the patient's phone only**. Nothing is sent from home.
3. At the clinic, the patient scans the **arrival QR code** on the kiosk's welcome screen (or shows the nurse their own code). Their check-in is sent and they get their number straight away.
4. **Their place in line starts when they scan**, the same as a kiosk patient. Home check-in skips the kiosk, not the queue.

Safeguards:
- The QR code changes every minute and works for 5 minutes, so it can't be photographed and used from home.
- Only the kiosk shows it (it uses the kiosk's secret key). The waiting-room TV does not show a QR code.
- If someone picks emergency symptoms at home, the phone tells them to call 913 or go to the emergency room now.
- Scanning twice gives the same number. At most 30 home check-ins a minute per clinic.

## Emergency checks and fairness

- Choosing emergency symptoms sends the patient to the **nurse first**, not straight to the doctor. Patients see this before they finish: "If it isn't an emergency, you'll stay in your place in the normal line."
- When a nurse changes a priority, the patient **always keeps their arrival time**. There is no option to send anyone to the back of the line.
- Every priority change is recorded with the nurse's name and time, and shown on the patient's record.
- **Repeat-emergency hint (staff only):** if the same phone or ID number was checked in as an emergency before and a nurse lowered it, the nurse sees a short note. It's a hint only; every patient is still assessed.

## Patient's own QR code (scanned by the nurse)

Patients who checked in at home can also show their **own** QR code, and the nurse scans it from the staff screen (**Scan patient's code**, using the tablet's camera).

- **Before check-in:** the code holds the patient's saved answers. The nurse's scan checks them in (the nurse being there proves they've arrived), and the patient's phone shows their number by itself a few seconds later.
- **After check-in:** the code just identifies the visit, so the nurse's scan opens the patient's record.
- **WhatsApp:** at home, the WhatsApp number is required. **Send my code to my WhatsApp** opens WhatsApp with a message to the patient's own number containing a link to their code; they tap send. At the clinic they open the chat, tap the link and show the code, with no searching through the phone.
- The code is in the part of the link after `#`, which browsers never send to the website's server, so the patient's answers stay on their phone and in their own WhatsApp until the nurse scans them.
- Scanning needs a browser with QR support (Chrome on Android tablets such as the Samsung Galaxy Tab). On other devices the patient can scan the clinic's code instead.
- Sending the message automatically (without the patient tapping send) would need Meta's paid WhatsApp Business API and a server, so it isn't used.

## Nurse and doctor screens

The two tabs now do different jobs.

**Reception** (accounts with the *Reception / nurse* role see only this screen)
- **Needs triage:** new arrivals, most urgent first, then by arrival time. **Call next to triage** calls the next one to the Triage room.
- The patient's record puts the nurse's work first: **1. Vital signs** (dangerous readings raise priority), **2. Priority** with its history, allergies and conditions, then **3. Triage done: send to doctor**, which saves the vitals and moves the patient to the doctor's list. They keep their place in line.
- **Move several at once:** tick patients in the Needs triage list (or the top box for everyone), then **Send N to the doctor**. Each keeps their place in line; the panel notes how many have no vital signs yet.
- **Sent to the doctor:** patients already triaged; **Take back to triage** if needed.

**Doctor**
- **Ready for you:** only patients the nurse has finished triaging. Emergencies the nurse hasn't reached yet are shown in red at the top.
- **My room** is remembered on each device; **Call next patient** calls the next ready patient to that room.
- The record leads with the summary, then vital signs (read-only), symptoms, history, questions to ask, and a **Doctor's note** (included in the FHIR export).
- Doctors can't change triage priority; they see it and its history.

## Who can do what

| | Reception / nurse account | Doctor account |
| --- | --- | --- |
| Reception screen (queue, vital signs, priority, send to doctor) | Yes | Yes |
| Doctor screen | No | Yes |
| Write doctor's notes | No (also blocked in the database) | Yes |
| Download records for the EHR (FHIR) | No | Yes |

Reception staff still see the patient details they need for triage on screen, so this controls the app's tools, not what someone could copy by hand from the screen.

## Downloading records

Doctor accounts have a **Download records** panel on the Doctor screen: pick **From** and **To** dates (up to one year at a time), then:

- **Spreadsheet (Excel):** a CSV file that opens in Excel or Google Sheets, one row per check-in with 40 columns: patient details, symptoms, warning signs, priority and its changes, vital signs, times (arrived, sent to doctor, called, seen, minutes until seen), status, and the patient's and doctor's notes.
- **Health record file (FHIR):** the same visits as an HL7 FHIR R4 bundle for import into an EHR.

Who can read what is enforced in the database:
- **Doctor accounts** can read their own clinic's full history.
- **Reception / nurse accounts** can only read check-ins from the last 24 hours (the day's queue), so they can't pull old records even outside the app.
- **No one** can read another clinic's records, and the platform admin can't read patient records at all.
