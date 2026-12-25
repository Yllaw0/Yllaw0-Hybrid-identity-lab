# Hybrid Identity Lab: Active Directory + Microsoft Entra ID

A hands-on lab that builds an on-premises Active Directory domain from scratch, synchronizes it to Microsoft Entra ID with Entra Connect Sync, and secures the cloud side with Conditional Access, self-service password reset, and Entra ID Protection risk policies. Every stage was tested, and every problem I hit is documented with how I found and fixed it.

All users in this lab are fictional. IP addresses, MAC addresses, tenant details, object IDs, and other identifying values are blurred in the screenshots.

## Architecture

```mermaid
flowchart LR
    subgraph ONPREM["On-premises lab (VirtualBox, NAT Network 10.10.10.0/24)"]
        DC01["DC01 - Windows Server 2025<br/>AD DS + DNS + Entra Connect Sync<br/>hybridlab.local"]
        CLIENT01["CLIENT01 - Windows 11 Enterprise<br/>domain-joined"]
        CLIENT01 -- "Kerberos logon, Group Policy, DNS" --> DC01
    end
    subgraph CLOUD["Microsoft Entra ID tenant (P2)"]
        USERS["Synced users and groups"]
        CA["Conditional Access (5 policies)"]
        IDP["Entra ID Protection"]
        SSPR["Self-service password reset"]
    end
    DC01 -- "Password hash sync, scoped to HybridLab OUs" --> USERS
    SSPR -- "Password writeback" --> DC01
    USERS --> CA
    IDP --> CA
```

## Skills demonstrated

| Area | What I did |
|---|---|
| Active Directory | Built a forest and domain, designed an OU structure, created role-based security groups, separated admin accounts, ran joiner/mover/leaver workflows |
| Group Policy | Domain password and lockout policy, OU-targeted computer and user GPOs, verified with `gpresult` |
| PowerShell automation | CSV-driven bulk provisioning with error handling and safe re-runs, pipeline bulk changes, audit reports |
| Hybrid identity | Entra Connect Sync with password hash sync, OU-scoped filtering, UPN suffix strategy, password writeback, sync error troubleshooting |
| Cloud access control | Replaced security defaults with Conditional Access, break-glass account, legacy authentication block, report-only testing |
| Identity protection | Triggered and investigated sign-in risk and user risk, confirmed automatic remediation |
| Troubleshooting | UEFI boot failure, NAT DNS, non-elevated permissions, OU scoping, sync conflicts, writeback registration, report lag |

## Environment

| Component | Details |
|---|---|
| Hypervisor | Oracle VirtualBox on a Windows host (32 GB RAM) |
| Lab network | VirtualBox NAT Network `HybridLab-Net`, 10.10.10.0/24 |
| DC01 | Windows Server 2025 Standard Evaluation (Desktop Experience), 4 GB RAM, 2 vCPU, static IP, AD DS + DNS + Entra Connect Sync |
| CLIENT01 | Windows 11 Enterprise Evaluation, 4 GB RAM, 2 vCPU, domain-joined |
| Domain | `hybridlab.local` (NetBIOS `HYBRIDLAB`), forest and domain functional level Windows Server 2025 |
| Cloud | Dedicated Microsoft Entra ID tenant with Entra ID P2 |

## Repository contents

```
README.md
scripts/
  Create-BulkUsers.ps1   # CSV-driven bulk user provisioning
  newusers.csv           # 20 fictional employees (no passwords)
  Admin-Commands.ps1     # reference of the one-off commands used in each stage
screenshots/             # evidence for each stage, sensitive values blurred
```

---

## Stage 1: Build the server VM

**Goal:** a Windows Server 2025 VM on an isolated lab network with internet access, ready to become a domain controller.

1. Created a dedicated Entra ID tenant with a P2 license for this project, separate from my other lab tenant.
2. Created a VirtualBox **NAT Network** (`HybridLab-Net`, 10.10.10.0/24). A NAT Network lets lab VMs reach each other and the internet while staying separate from my home network. A plain NAT adapter would have isolated each VM, so the client could never have reached the domain controller.
3. Installed Windows Server 2025 with **Desktop Experience** (Server Core has no GUI).
4. Installed Guest Additions, set the time zone (Kerberos fails if clocks drift more than 5 minutes), renamed the server to `DC01`, and gave it a static IP.

![NAT Network created in VirtualBox](screenshots/01-nat-network.png)
*Lab NAT Network `HybridLab-Net` with DHCP enabled.*

![DC01 adapter attached to the NAT Network](screenshots/02-adapter-nat-network.png)
*DC01's adapter attached to the NAT Network, not plain NAT.*

![Windows Server setup](screenshots/05-windows-setup.png)

![Server Manager dashboard](screenshots/06-server-manager.png)

![DC01 local server properties](screenshots/07-dc01-local-server.png)
*Renamed to DC01 and set to Central time.*

![Static IP configuration](screenshots/08-static-ip.png)
*A domain controller needs a fixed address because every domain member finds it by IP.*

### Troubleshooting: black screen on boot (UEFI)

With UEFI enabled, the VM stayed on a black screen and the installer never appeared. The "Machine failure" panel was only a harmless thumbnail notice. Disabling UEFI (Windows Server does not require it) and switching the graphics controller to VBoxVGA fixed it immediately.

![Black screen with UEFI enabled](screenshots/03-uefi-black-screen.png)

![UEFI setting in VirtualBox](screenshots/04-uefi-setting.png)

### Troubleshooting: DNS failing on the NAT Network

After setting the static IP with the NAT gateway as DNS, name resolution failed. Testing a raw IP on port 443 succeeded, which isolated the problem to DNS only: the VirtualBox NAT Network gateway does not answer DNS queries by default. Pointing DNS at public resolvers fixed it until DC01 became its own DNS server in Stage 2.

![DNS resolution failing](screenshots/09-dns-failure.png)

![Raw IP test succeeds, isolating DNS](screenshots/10-dns-diagnosis.png)

![Connectivity confirmed after the DNS fix](screenshots/11-connectivity-fixed.png)

---

## Stage 2: Install Active Directory and DNS

**Goal:** promote DC01 to the first domain controller of a new forest and confirm the domain is healthy.

1. Installed the **AD DS** role, then promoted DC01 into a new forest, `hybridlab.local`, with DNS and Global Catalog.
2. Pointed DC01's DNS at itself (its own IP, then loopback). AD stores the records that clients use to find domain controllers in its own DNS, so a DC must not use public DNS on its adapter.
3. Added **DNS forwarders** (8.8.8.8 and 1.1.1.1) so DC01 can still resolve internet names.
4. Verified the domain, the SRV record clients use to locate a DC, internet resolution, and DC health.

![Forest promotion review](screenshots/12-forest-review.png)

![DNS forwarders validated](screenshots/13-dns-forwarders.png)

![Domain, SRV record and connectivity checks](screenshots/14-ad-verification.png)
*`Get-ADDomain`, the `_ldap._tcp.dc._msdcs` SRV record, and internet connectivity through the forwarders.*

![Domain Controllers OU showing DC01](screenshots/17-domain-controllers.png)

### Troubleshooting: dcdiag errors on a new DC

`dcdiag /q` reported DFSR, RID allocator and DNS registration errors. Their timestamps matched the first boot after promotion, before DNS pointed at DC01 itself. Re-registering DNS and restarting Netlogon resolved the registration error, and a targeted RID manager test passed. The DFSR warning clears on its own after 24 hours on a new DC.

![dcdiag errors](screenshots/15-dcdiag.png)

![DNS re-registration and RID manager test](screenshots/16-dns-rid-fix.png)

---

## Stage 3: Build the organization

**Goal:** a realistic OU structure, role-based groups, a separate admin account, and practice with the identity lifecycle.

```
hybridlab.local
└── HybridLab
    ├── Users
    │   ├── IT
    │   ├── HR
    │   ├── Sales
    │   └── Finance
    ├── Groups
    ├── Computers
    ├── Admins
    └── Disabled Users
```

- A single top-level `HybridLab` OU keeps lab objects apart from built-in containers and makes sync scoping simple later.
- Security groups follow an `SG-<Department>` naming convention.
- A dedicated admin account (`adm-rjohnson`) in Domain Admins separates daily use from privileged work.
- Joiner, mover and leaver workflows:
  - **Joiner:** new hire created by copying a template user, so groups and department come along automatically.
  - **Mover:** user moved to the new OU, attributes updated, old group removed to prevent access creep.
  - **Leaver:** account disabled, password reset, groups removed, description stamped, moved to Disabled Users. Disabled rather than deleted, so the SID and audit trail survive.

![OU structure](screenshots/18-ou-structure.png)

![User attributes](screenshots/19-user-attributes.png)

![SG-IT membership](screenshots/20-sg-it-members.png)

![Admin account in Domain Admins](screenshots/21-admin-account.png)

![Joiner inherits SG-Sales](screenshots/22-joiner.png)

![Mover with only the new group](screenshots/23-mover.png)

![Leaver in Disabled Users](screenshots/24-leaver.png)

### Troubleshooting: blank values from PowerShell

`Get-ADUser` returned names and departments but a blank `Enabled` value for every user except my own admin account, and even the raw `userAccountControl` attribute came back empty. `whoami /groups` showed Domain Admins as **"Group used for deny only"**: the PowerShell window was not elevated, so User Account Control had filtered out my admin rights. Windows Server 2025 restricts account status attributes from non-privileged readers. In an elevated session, every value appeared.

![Blank userAccountControl](screenshots/25-blank-uac.png)

![Domain Admins as deny only](screenshots/26-whoami-deny-only.png)

![Correct values in an elevated session](screenshots/27-enabled-fixed.png)

---

## Stage 4: Group Policy

**Goal:** domain-wide password rules, OU-targeted policies, and proof that they apply to a real client.

1. **Default Domain Policy:** minimum length 12, complexity on, no forced expiration (current NIST and Microsoft guidance), lockout after 10 attempts for 15 minutes. Password and lockout rules for domain accounts only take effect at the domain level.
2. Built **CLIENT01** (Windows 11 Enterprise) and joined it to the domain.
3. `CMP - Workstation Security Baseline`, linked to the Computers OU: a logon banner and a 15-minute inactivity lock.
4. `USR - Sales Restrictions`, linked to the Sales OU: blocks Control Panel.
5. Verified with `gpresult`: the Sales policy applies to a Sales user and not to an IT user on the same PC.

![Account lockout policy](screenshots/28-lockout-policy.png)

![Effective password policy](screenshots/29-password-policy.png)

![CLIENT01 joined to the domain](screenshots/31-domain-join.png)

![Domain user signed in on CLIENT01](screenshots/32-whoami-jcarter.png)

![Workstation baseline settings](screenshots/33-gpo-security-options.png)

![Sales GPO linked to the Sales OU](screenshots/34-gpo-sales-link.png)

![Logon banner from the workstation GPO](screenshots/36-logon-banner.png)

![gpresult for an IT user](screenshots/37-gpresult-james.png)
*IT user: the Sales policy does not apply.*

![gpresult for a Sales user](screenshots/38a-gpresult-daniel.png)

![Sales policy applied](screenshots/38b-gpresult-daniel.png)
*Sales user on the same PC: `USR - Sales Restrictions` applies.*

### Troubleshooting: Windows 11 install and the missing banner

- **Windows 11 black screen:** the same UEFI display issue as DC01. Windows 11 requires TPM and Secure Boot, so after disabling UEFI I used the `LabConfig` registry keys during setup to bypass the hardware checks. Acceptable in a lab, never on a production device.
- **Banner did not appear:** CLIENT01 had joined into the built-in `Computers` container, which cannot receive GPOs. Moving it into `HybridLab\Computers` fixed it, and `redircmp` makes future joins land in the OU automatically.

![LabConfig bypass](screenshots/30-labconfig-bypass.png)

![CLIENT01 in the HybridLab Computers OU](screenshots/35-client-ou.png)

---

## Stage 5: PowerShell bulk tasks

**Goal:** automate provisioning and admin work the way it is done in production.

[`Create-BulkUsers.ps1`](scripts/Create-BulkUsers.ps1) reads [`newusers.csv`](scripts/newusers.csv) and:

- builds each user's OU path and group name from their department
- asks for the initial password at run time (`Read-Host -AsSecureString`), so no password is ever stored in a file
- skips users who already exist, so it is safe to re-run (idempotent)
- uses `try`/`catch` with `-ErrorAction Stop`, so one failure is logged and the rest continue
- was rehearsed with `-WhatIf` before any real change

I built it in steps: a dry run that only printed names, then a `-WhatIf` rehearsal, then the real run.

![CSV imported](screenshots/39-csv-import.png)

![Single user created by command](screenshots/41-test-user.png)

![Dry-run script](screenshots/42-script-dryrun.png)

![Dry-run output](screenshots/43-dryrun-output.png)

![WhatIf rehearsal](screenshots/44-whatif.png)

![20 users created](screenshots/45-created.png)

![SG-IT after the bulk run](screenshots/46-sg-it-bulk.png)

![Second run skips everyone](screenshots/47-skipped.png)
*The second run created nothing: idempotent.*

Bulk changes with the pipeline (company name for all active users, Sales manager assigned to active Sales staff only) and three audit reports exported to CSV: a user directory, never-logged-in (stale) accounts, and Domain Admins membership for an access review. See [`Admin-Commands.ps1`](scripts/Admin-Commands.ps1).

![Bulk changes verified](screenshots/48-bulk-changes.png)

![Never-logged-in report](screenshots/49-never-logged-in.png)

![Password policy enforced](screenshots/40-password-policy-enforced.png)
*My own Stage 4 policy rejected a short password. A failed `New-ADUser` can leave a disabled partial account behind, so I checked for and removed it before retrying.*

---

## Stage 6: Entra Connect Sync

**Goal:** synchronize on-prem identities to Entra ID securely, then break and fix a sync error.

1. **UPN suffix strategy:** `.local` cannot be verified in Entra, so I added the tenant's `onmicrosoft.com` domain as an alternative UPN suffix and moved synced users to it with PowerShell. The admin account stays on `.local` on purpose.
2. Installed **Entra Connect Sync** with a custom configuration:
   - password hash synchronization
   - **OU filtering:** only `Users`, `Groups` and `Disabled Users` sync; `Admins` and `Computers` are excluded, so on-prem admin accounts never exist in the cloud
   - password writeback for SSPR
3. Enabled the AD Recycle Bin, which the installer recommended.
4. Verified in Entra: synced users, a disabled leaver arriving disabled, and groups sourced from Windows Server AD.

![UPN suffix added](screenshots/50-upn-suffix.png)

![Users on the new UPN suffix](screenshots/51-upn-updated.png)

![OU filtering](screenshots/52-ou-filtering.png)

![Optional features](screenshots/53-optional-features.png)

![Configuration complete](screenshots/54-config-complete.png)

![Synced user in Entra](screenshots/55-synced-user.png)

![Disabled leaver in the cloud](screenshots/56-aisha-disabled.png)

![Group sourced from Windows Server AD](screenshots/57-sg-it-synced.png)

### Break and fix: sync conflicts

**Hypothesis 1, duplicate proxy address:** I gave two users the same `proxyAddresses` value, expecting a duplicate attribute error. Connect Health reported 0 errors. Microsoft Graph Explorer showed why: Entra had not stored the synced address at all for these unlicensed users, so nothing conflicted. The hypothesis was disproved by the data, not assumed.

![Connect Health with no errors](screenshots/58-connect-health.png)

![Graph shows the address was never stored](screenshots/59-proxy-hypothesis.png)

**Hypothesis 2, UPN conflict:** I created a cloud-only user, then set an on-prem user's UPN to the same value. Entra rejected the change and Graph showed a `PropertyConflict` on `UserPrincipalName`. The user kept signing in normally, which is duplicate attribute resiliency at work. AD is the source of truth for synced users, so I reverted the UPN on-prem, ran a delta sync, and confirmed the error cleared.

![PropertyConflict on UserPrincipalName](screenshots/60-upn-conflict.png)

![Error cleared after the fix](screenshots/61-conflict-cleared.png)

> Ticket note: *Sync error, PropertyConflict on UserPrincipalName. Value already owned by a cloud-only account. Root cause: incorrect UPN change on-prem. Fix: reverted the UPN in AD, forced a delta sync, confirmed the error cleared through Graph.*

I also investigated a "password hash sync heartbeat skipped" alert email. I verified it in the portal instead of clicking the email, checked the event logs (only a harmless sign-in UI warning), and proved password hash sync worked by changing a password in AD and signing in to the cloud with it. It was first-run noise.

---

## Stage 7: Hybrid security features

### Password writeback and SSPR

Writeback failed during the first install ("No agents capable of performing password writeback"). Re-running the Entra Connect configuration registered it, and the portal confirmed the on-premises writeback client was running. I then enabled **SSPR** for a pilot group, using the Authenticator app, now managed through the converged authentication methods policy (SMS and voice stay off because of SIM-swap risk).

A user reset her password in the cloud, and AD's `PasswordLastSet` updated within seconds.

![No writeback agent detected](screenshots/62-no-writeback-agent.png)

![Reconfiguration without the writeback warning](screenshots/63-writeback-reconfigured.png)

![Writeback client running](screenshots/64-writeback-running.png)

![Authentication methods policy](screenshots/65-auth-methods.png)

![Cloud password reset](screenshots/66-sspr-reset.png)

![AD PasswordLastSet updated](screenshots/67-passwordlastset-sspr.png)

### Restrict admin center access

A regular synced user could browse the Entra admin center, giving any phished account a map of the directory. I restricted portal access for non-admins. This only hides the portal; Graph and PowerShell can still read directory data, so it is a hardening step, not a security boundary.

![Admin center blocked for a regular user](screenshots/68-admin-center-blocked.png)

### Break-glass account and Conditional Access

Before disabling security defaults, I created a cloud-only **break-glass** Global Admin with MFA and an exclusion group, `CA-Exclude-BreakGlass`, so no policy can ever lock every admin out.

| Policy | Purpose |
|---|---|
| CA001 | Require MFA for all users |
| CA002 | Require MFA for admins (defense in depth) |
| CA003 | Block legacy authentication (Exchange ActiveSync, other clients) |
| CA004 | Require MFA every time for medium and high sign-in risk (P2) |
| CA005 | Require MFA and a password change for high user risk (P2) |

CA001 to CA003 ran in **report-only** mode first. The sign-in log showed exactly what each would do before I turned them on.

![Break-glass exclusion group](screenshots/69-break-glass-group.png)

![Report-only results](screenshots/70-report-only.png)

![All five policies on](screenshots/71-ca-policies.png)

### Testing risk policies

**Sign-in risk (CA004):** I signed in through Tor. Entra flagged an *Anonymous IP address* detection (medium and high), CA004 forced MFA, and the risk was automatically remediated. A control sign-in from a normal network did not trigger CA004, which proved the policy fired because of risk. The detections reached the reports later than the policy decision did.

![CA004 risk condition](screenshots/72-ca004-conditions.png)

![CA004 applied to the Tor sign-in](screenshots/73-tor-ca004.png)

![Control sign-in without CA004](screenshots/74-control-signin.png)

![Anonymous IP detections, remediated](screenshots/75-risk-detections.png)

**User risk (CA005):** I confirmed the user compromised through Microsoft Graph (`confirmCompromised`), raising her risk to high. At her next sign-in, CA005 required MFA and a password change. The change was written back to AD, and her risk changed to remediated at the same minute as the new `PasswordLastSet`.

![Confirm compromised through Graph](screenshots/76-confirm-compromised.png)

![User at high risk](screenshots/77-high-risk.png)

![Forced change written back to AD](screenshots/78-passwordlastset-ca005.png)

![Risk remediated](screenshots/79-remediated.png)

---

## Lessons learned

| Issue | Root cause | Fix |
|---|---|---|
| VM black screen on boot | UEFI firmware display issue in VirtualBox | Disabled UEFI; LabConfig bypass for Windows 11 |
| No DNS from the static IP | NAT Network gateway does not answer DNS | Public resolvers, then DC01 as DNS with forwarders |
| Lab client could not reach the DC | Plain NAT isolates each VM | NAT Network shared by both VMs |
| Blank `Enabled` values in PowerShell | Non-elevated session, admin rights filtered by UAC | Elevated terminal; `whoami /groups` to confirm |
| GPO not applying to CLIENT01 | Computer in the built-in Computers container | Moved to the OU; `redircmp` for future joins |
| Partial account after a failed create | `New-ADUser` creates first, sets the password second | Check for and remove the leftover before retrying |
| Wrong UPN applied in bulk | Placeholder left in a variable | Print variables before any change without `-WhatIf` |
| Expected sync conflict did not occur | Entra did not store proxy addresses for unlicensed users | Verified with Graph and used a UPN conflict instead |
| Writeback failed on install | Cloud side not ready during the first configuration | Re-ran the configuration once setup settled |
| Risk not in reports | Reports lag real-time policy decisions | Confirmed with a control sign-in, then waited |

## Notes

- Entra Connect was installed on the domain controller to save resources. In production, Microsoft recommends a dedicated server.
- In production, the UPN suffix would be a verified custom domain instead of `onmicrosoft.com`.
- Hardware security (TPM, Secure Boot) was disabled on the lab VMs; production devices should keep both.
