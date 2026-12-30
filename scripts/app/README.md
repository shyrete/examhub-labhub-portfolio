# EU ExamHub: demo exam application (TFE)

Theory exam platform for the School of Technology: **AZ-802: Administering Windows Server** and
**AWS Certified Cloud Practitioner (CLF-C02)**. 32 original questions (16 per exam).
Written by "the school's developers"; the TFE team hosts it.

## What's inside
| Path | What it is |
|---|---|
| `sql/01-create-database.sql` | Database `ExamHub`, tables, settings, access for the app account (`-Variable AppAccount=...`) |
| `sql/03-app-login.sql` | The same app login on the secondary replica EXSQL02 (logins are not replicated) |
| `sql/02-seed-questions.sql` | The 2 exams and the original question bank |
| `web/index.html`, `app.js`, `app.css` | The pages students and the Exam Office see |
| `web/api.ashx` | Server code (classic ASP.NET, compiled by IIS on first use) |
| `web/web.config` | Connection string to the **AG listener**, admin group, security headers |
| `tools/make_seed.py` | Regenerates the seed SQL (edit the questions there) |
| `tools/mock_server.py` | Local preview without IIS/SQL: `python tools/mock_server.py` then http://127.0.0.1:8088 |

## Features
- **Training mode:** exam simulation (timed, random questions, mark for review, review screen),
  practice by domain (instant feedback + explanation), review my mistakes, my progress (domain grid + history).
- **Exam mode** (Admin page, group `CORP\ExamHub-Teachers`): students only see the exams the Exam Office opens,
  one official attempt each, results hidden until published.
- Tracking per student by **UPN** (sign-in address).
- **Answers never lost:** saved after each click + every 30 s; during a failover they wait in the browser
  and are re-sent; the server retries SQL for ~10 s.
- Footer shows which **web server** (EXWEB01/02) and which **SQL replica** answered: use it in the failover tests.

## Deployment (aligned with the cahier des charges, 8 Dec 2026)
Fixed names: listener **EXSQL-LST = 10.10.20.30** (port 1433) · web servers **EXWEB01 (.21) / EXWEB02 (.22)** ·
NLB virtual IP **10.10.20.20** = `examhub.corp.eubs.lab` · app identity **CORP\gmsaExamHub$** (plan B: `CORP\svc-examhub`).
Everything is run from **ADMIN01**.

1. **Before M3 step 6 (DC01):** KDS root key, then the gMSA, allowed for the 2 web servers only:
   `New-ADServiceAccount gmsaExamHub -DNSHostName gmsaExamHub.corp.eubs.lab -PrincipalsAllowedToRetrieveManagedPassword EXWEB01$,EXWEB02$`
   (it must exist before step 2, because the SQL login points to it).
2. **M3 (SQL):** on EXSQL01 run `01` (with `-Variable 'AppAccount=CORP\gmsaExamHub$'`) then `02`; FULL backup;
   add `ExamHub` to the availability group; listener EXSQL-LST; then `03` on **EXSQL02** (logins are not replicated).
3. **M2 (web):** on EXWEB01 and EXWEB02: IIS + ASP.NET 4.8 + Windows Authentication; `Install-ADServiceAccount gmsaExamHub`;
   **copy `web\` to `C:\inetpub\ExamHub` on each server, by script from ADMIN01** (no shared folder: each web server
   keeps working alone); NTFS read for the app account; app pool identity = the gMSA (no password);
   disable anonymous, enable Windows authentication:
   `Set-WebConfigurationProperty -PSPath IIS:\ -Location 'ExamHub' -Filter system.webServer/security/authentication/anonymousAuthentication -Name enabled -Value false`
   `Set-WebConfigurationProperty -PSPath IIS:\ -Location 'ExamHub' -Filter system.webServer/security/authentication/windowsAuthentication -Name enabled -Value true`
   HTTPS certificate; NLB cluster; DNS `examhub.corp.eubs.lab` → 10.10.20.20.
4. **M7:** SPN `HTTP/examhub.corp.eubs.lab` on the gMSA (Kerberos; until then Windows authentication falls back to NTLM);
   Microsoft Entra application proxy (connector on ADMIN01) with Kerberos constrained delegation; assign the app to students.

⚠️ Production notes: `TrustServerCertificate=True` is for the lab only (use a CA certificate on SQL);
the question bank can only be reloaded while no attempt exists, to protect student history.
