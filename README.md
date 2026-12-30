# EU ExamHub & LabHub — Highly available exam platform and isolated practice labs

> **Training case study.** The scenario is fictional: this project was not commissioned or approved by EU Business School and is not affiliated with it.
> Built during my systems & cloud administration training at **DigitalCity / Bruxelles Formation** (Brussels, December 2026), in a team of two.

🇫🇷 [Résumé en français](#-résumé-en-français) plus bas.

---

## 1. The challenge

A business school opens a *School of Technology* (Microsoft and AWS cloud certifications) and needs two platforms:

- **ExamHub**: online theory exams, fair and secure, in the exam room and from home.
- **LabHub**: hands-on practice labs where each student gets their own isolated copy of a course.

We turned this into **four commitments**, used as the reading grid for the whole project:

| # | Commitment | In practice |
|---|---|---|
| 1 | ExamHub is highly available | The exam continues if a web, SQL or file server fails |
| 2 | Fair and secure exams | Exam-room PCs open only ExamHub, single sign-on, MFA |
| 3 | LabHub is isolated and self-service | One lab per student, no route to ExamHub or other labs |
| 4 | Connected ecosystem | Teams, e-mail and Planner with the same account as everywhere else |

Our role was the **infrastructure**: servers, network, identity, availability, backups. Not the application code.

## 2. Proposed production architecture

📄 [`docs/Schema-production-v2.pdf`](docs/Schema-production-v2.pdf) — 3 pages: map, the 43 numbered elements, addressing / firewall flows / resilience.

- **Headquarters in Geneva**: everything doubled — 2 ISPs, 2 firewalls (active/passive), 2 stacked core switches, a 3-node Hyper-V cluster (N+1) and a dual-controller SAN.
- **One VLAN per security zone**: administration, identity (tier 0), web, data. Everything not explicitly allowed is denied.
- **Two campuses** (Barcelona, Munich): local domain controller, IPsec VPN to headquarters with 4G backup.
- **LabHub in an isolated zone**: own switch on a separate firewall port, separate AD forest with no trust, only port 443 published.
- **Azure Switzerland North** for backup (immutable vault), Site Recovery, cluster witness, Azure Arc and Update Manager.
- **Exam-week targets:** RPO 15 minutes, RTO 1 hour.

## 3. What we built in the lab

📄 [`docs/Schema-labo-v2.pdf`](docs/Schema-labo-v2.pdf)

The classroom hardware imposed the layout: **3 machines linked only by the class LAN**, so one machine = one site.

| Machine | Simulates | RAM used |
|---|---|---|
| HPE ProLiant server | ExamHub headquarters (web, SQL, files — all doubled) | 29 GB |
| PC 1 | Munich campus (own DC, exam room) | 17 GB |
| PC 2 | LabHub platform (separate domain, behind NAT) | 37 GB |
| **Total** | | **83 GB** |

The class LAN plays the role of the Internet. Sites are linked by static routes between **pfSense** firewall/routers instead of a VPN. Two real cloud services: **Azure for Students** and a **Microsoft 365** tenant.

### Missions

| Mission | What | Built by |
|---|---|---|
| M1 | Foundation: 3 sites, 2 AD forests without trust, Windows LAPS, VM deployment by script | Both |
| M2 | ExamHub web: 2 IIS servers, NLB cluster, gMSA, HTTPS | Me |
| M3 | ExamHub data: SQL Server Always On (synchronous), listener, Azure Cloud Witness | Me |
| M4 | Exam-room PCs: kiosk-style lockdown GPO, pfSense rules (DC + ExamHub only) | Teammate |
| M5 | LabHub: one lab per student by script (differencing disks, private switch, port ACLs) | Teammate |
| M6 | LabHub access from home: RD Gateway + RD Web on port 443 only | Teammate |
| M7 | Hybrid identity (Entra Connect Sync, seamless SSO, conditional access MFA), Azure Arc, Update Manager, SQL backups | Me |
| M8 | Storage: DFS namespace + DFS Replication to Munich | Me |
| M9 | Microsoft 365: Teams live class, e-mail, Planner with AD-synced accounts | Teammate |

## 4. What worked — failures we caused on purpose

| Test | Result |
|---|---|
| Web server EXWEB01 stopped | NLB: EXWEB02 answers alone, the student sees nothing |
| SQL planned failover | **5.7 s** |
| SQL real failure (service stopped on the primary) | **≈ 13 s** without answer, then the listener answers from the other replica — **0 answer lost** (synchronous commit) |
| File server DFS1 stopped | The single DFS path keeps working through DFS2, even for writes |
| DFS replication HQ → Munich | **< 30 s**; DFS1 resync after failure **< 3 min** |
| Lab isolation | A lab can't reach another lab or the school's DCs; control test from the RD Gateway succeeds |

**Why 13 s and not 5.7 s?** In a planned failover the cluster is told in advance. In a real failure it first has to *detect* that the primary is gone, then fail over. The test loop also polled every 2 s (± 2 s precision).

### 📸 Proofs

Screenshots taken during the missions. Personal accounts and tenant identifiers are masked.

**Web server down — NLB keeps ExamHub online.** EXWEB01 is stopped; the page footer shows that EXWEB02 answered.

![NLB failover](proofs/01-nlb-failover-exweb02-answers.png)

**SQL Server Always On — real failure.** Right: the test loop queries the listener every 2 s. After the SQL service is stopped on the primary, about 13 s without answer, then EXSQL01 takes over. Left: both replicas `HEALTHY` before the test.

![SQL real failover](proofs/02-sql-alwayson-real-failover-13s.png)

**DFS — replication to Munich, then DFS1 down.** A file created at headquarters is on FS-MUC 30 s later. With DFS1 stopped, the single path still works, even for writes (served by DFS2).

![DFS replication to Munich](proofs/03-dfs-replication-to-munich.png)
![DFS1 down, path still works](proofs/04-dfs1-down-path-still-works.png)

**Hybrid identity — only one OU goes to the cloud.** Entra Connect Sync filters on the `Sync-M365` OU: no admin account is synchronised.

![Entra Connect OU filtering](proofs/05-entra-connect-ou-filtering.png)

**One sign-in, then MFA.** Signed in to Windows once: ExamHub opens with no login box. Microsoft 365 only asks for an Authenticator approval with number matching.

![ExamHub without password](proofs/06-sso-examhub-no-password.png)
![MFA number matching](proofs/07-mfa-number-matching.png)

**LabHub isolation.** Control test from the RD Gateway (the only host allowed by the port ACLs): the labs answer on 3389. From a lab, other labs and the school's DCs are unreachable. A user outside the `Lab-Students` group is refused by the gateway.

![Control test from the gateway](proofs/08-labhub-control-test-from-gateway.png)
![Intruder refused by RD Gateway](proofs/10-rd-gateway-intruder-refused.png)

**Operations from Azure.** Four headquarters servers are registered in Azure Arc and visible in the Azure portal. In the lab, the two web servers (EXWEB01 and EXWEB02) are assigned to an Update Manager schedule: Sundays at 03:00.

![Azure Arc connected servers](proofs/09-azure-arc-connected-servers.png)

## 5. What didn't work (and what we learned)

| Problem | Cause | Fix / decision |
|---|---|---|
| Login window on ExamHub in the exam room | Intranet zone written by script, not applied | Edge `AuthServerAllowlist` policy — **check the visible effect, not just the setting** |
| `Get-ADComputer` unknown, names not resolved | Command run on the Hyper-V host (not domain-joined) instead of the admin VM | `hostname` first, always |
| `Test-ADServiceAccount` failed remotely | Kerberos double hop: credentials not forwarded | Run `Install-` / `Test-ADServiceAccount` locally on each web server |
| Azure Arc registration refused | Student subscription limits regions and requires MFA | Italy North region + MFA token (production: Switzerland North) |
| LabHub host disk full | 60 GB differencing disk | Converted and extended to 300 GB without rebuilding the VM |
| Passwords found in 3 scripts | Prompt text and PFX password in clear | Masked input + secret scan before publishing |
| HTML5 RD web client couldn't be installed | — | Kept classic RD Web Access + Remote Desktop client; HTML5 listed as an evolution |
| Windows Admin Center | Not enough time | Described for production, not installed in the lab |
| Entra application proxy | Not built | Described for production (exams from home with zero inbound port) |

## 6. Scripts

PowerShell (and one Bash script for Azure Cloud Shell), one folder per mission. The main deployment scripts are written to be **re-runnable**. VM deployment, the exam-room GPO and lab removal also support `-WhatIf`, to preview changes before applying them.

```
scripts/
├── M1-foundation/
├── M2-web-nlb/
├── M3-sql-alwayson/
├── M4-exam-room/
├── M5-labhub-labs/
├── M6-labhub-access/
├── M7-identity-azure/
├── M8-dfs/
└── app/            # small demo ExamHub app (SQL + web)
```

No passwords, keys or tenant identifiers are stored in this repository: secrets are entered at run time.

## 7. Lab vs production

| Element | Lab | Production |
|---|---|---|
| Headquarters | 1 ProLiant server, 1 network | 3-host Hyper-V cluster + SAN, 8 VLANs |
| Site links | Static routes on the class LAN | IPsec VPN between HA firewalls + 4G backup |
| Firewalls | 1 pfSense per site | 2 firewalls in HA per site |
| SQL Server | 2025 Standard Developer (free) | Standard licence, same config, TDE |
| Certificates | Self-signed, deployed by GPO | Internal PKI (AD CS) or public certificate |
| Identity sync | Entra Connect on the admin VM, shared admin | Dedicated tier-0 server with TPM, named admins + break-glass accounts |
| Azure region | Italy North (student subscription) | Switzerland North |
| RPO measured | 30 min (log backup every 30 min) | Target 15 min |

**Next steps for production:** internal PKI everywhere, Windows 11 assigned-access kiosk + AppLocker, Azure Site Recovery tested quarterly, Azure Monitor alerts, load test with 1,500 students, HTML5 web client and self-service portal for LabHub, data protection impact assessment (GDPR / Swiss nLPD).

## Tech stack

Windows Server 2025 · Hyper-V (incl. nested) · Active Directory (2 forests) · Group Policy · Windows LAPS · gMSA · IIS · NLB · SQL Server Always On · Failover Clustering · DFS-N / DFS-R · Remote Desktop Services (RD Gateway, RD Web) · pfSense · Microsoft Entra ID · Entra Connect Sync · Conditional Access / MFA · Microsoft 365 · Azure Arc · Azure Update Manager · Azure Storage (Cloud Witness) · PowerShell · Bash · Git

---

## 🇫🇷 Résumé en français

Projet de fin de formation (DigitalCity / Bruxelles Formation, décembre 2026), réalisé en binôme, sur un scénario fictif : une école de commerce qui ouvre une école de technologie et a besoin de deux plateformes. **ExamHub** pour des examens en ligne équitables et sécurisés, et **LabHub** pour des labs pratiques isolés, un par étudiant.

Nous avons conçu une **architecture de production** complète (siège à Genève entièrement redondant, deux campus autonomes, zone LabHub isolée, reprise dans Azure), puis construit une **maquette** sur trois machines de la classe. Nous avons **provoqué trois pannes** (serveur web, serveur SQL, serveur de fichiers) : l'examen ne s'est jamais arrêté, sans aucune réponse perdue. Les problèmes rencontrés, leurs causes et nos corrections sont documentés, ainsi que les écarts entre le labo et la production.

---

## Team and credits

Project built as a team of two:

- **Shyrete Neziri** — production architecture (shared), foundation M1 (shared), web high availability (M2), SQL Server Always On (M3), hybrid identity & Azure (M7), DFS storage (M8).
- **[@Far-Ri](https://github.com/Far-Ri)** — exam-room PCs (M4), LabHub (M5, M6), Microsoft 365 (M9).

## About me

Career switcher into systems & cloud administration, based in Brussels.
**Microsoft Certified: Windows Server (AZ-802)** · **Microsoft Certified: Azure Administrator Associate (AZ-104)** · **AWS Certified Cloud Practitioner (CLF-C02)**
🔗 [LinkedIn](https://www.linkedin.com/in/shyrete-neziri)
